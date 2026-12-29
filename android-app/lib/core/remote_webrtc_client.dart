import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:pointycastle/export.dart';

import 'device_identity.dart';
import 'connection_policy.dart';
import 'host_proof.dart';
import 'lan_client.dart';
import 'trusted_pc_store.dart';
import 'video_liveness.dart';

/// Native Flutter client for the existing RemoteLink remote-signaling protocol.
/// Device enrollment and signed peer proof happen before controls are enabled.
enum RemoteConnectFailure { offline, peerPath, noRelay, relayStarting }

class RemoteLinkRemoteClient
    with PointerTiming, ControlEvents
    implements
        DragInputCapability,
        RecenterCapability,
        DesktopControl,
        ScreenRequestState {
  @override
  bool supportsRecenter = false;
  bool _supportsDrag = false;
  @override
  bool get supportsDrag => _supportsDrag;
  RemoteLinkRemoteClient(
    this.device, {
    required this.onStatus,
    this.onDiagnostic,
  });
  final void Function(String stage, String result)? onDiagnostic;

  static const bool _forceRelay = bool.fromEnvironment('REMOTELINK_FORCE_TURN');
  static const bool _diagnostic = bool.fromEnvironment(
    'REMOTELINK_DIAGNOSTICS',
  );
  final String _diagnosticId = DateTime.now().microsecondsSinceEpoch
      .toRadixString(36);
  String _diagnosticStage = 'created';

  void _trace(String stage) {
    _diagnosticStage = stage.split(' ').first;
    onDiagnostic?.call(
      _diagnosticStage,
      stage.contains(' ') ? stage.substring(stage.indexOf(' ') + 1) : 'ok',
    );
    if (_diagnostic) debugPrint('RemoteLinkDiag $_diagnosticId $stage');
  }

  void _traceFailure(Object error) {
    final category = switch (error) {
      SocketException() => 'network',
      HttpException() => 'http',
      WebSocketException() => 'websocket',
      HandshakeException() => 'tls',
      TimeoutException() => 'timeout',
      FormatException() => 'invalid_response',
      RemoteConnectFailure value => value.name,
      _ => error.runtimeType.toString(),
    };
    final status = error is HttpException
        ? RegExp(r'HTTP (\d{3})').firstMatch(error.message)?.group(1)
        : null;
    onDiagnostic?.call(
      'failure',
      '$_diagnosticStage: $category${status == null ? '' : ' HTTP $status'}',
    );
    if (!_diagnostic) return;
    debugPrint(
      'RemoteLinkDiag $_diagnosticId failure $_diagnosticStage $category${status == null ? '' : ' $status'}',
    );
  }

  final TrustedPc device;
  final void Function(String) onStatus;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);
  final List<double> _rtts = [];
  final List<RTCIceCandidate> _earlyCandidates = [];
  final List<Map<String, dynamic>> _pendingLocalCandidates = [];
  final Completer<void> _ready = Completer<void>();
  final Completer<void> _inputReady = Completer<void>();
  WebSocket? _signal;
  RTCPeerConnection? _peer;
  RTCDataChannel? _input;
  RTCDataChannel? _motion;
  RTCVideoRenderer? _screenRenderer;
  MediaStream? _remoteScreenStream;
  MediaStream? _ownedScreenStream;
  MediaStreamTrack? _remoteScreenTrack;
  MediaStreamTrack? _attachedScreenTrack;
  final VideoLiveness _videoLiveness = VideoLiveness();
  bool _videoBaselineSet = false;
  Timer? _screenDeadline;
  String? _monitorShare;
  String? _captureSource;
  bool _switchingToDesktop = false;

  @override
  String get desktopHint => switch (_captureSource) {
    'multiple' => 'View only · Use one active Windows display',
    'window' => 'Window shared · View only',
    'monitor' => 'Desktop touch unavailable · Check PC connection',
    _ => 'View only · Choose Entire Screen on the PC',
  };

  @override
  bool requestEntireDesktop() {
    if (_switchingToDesktop ||
        !connected ||
        !_screenShareActive.value ||
        !send('screen-share-stop')) {
      return false;
    }
    // Wait for the old source to be detached before asking for fresh PC consent.
    _switchingToDesktop = true;
    desktopCursor.value = null;
    _monitorShare = null;
    _screenSourceApproved = false;
    _screenShareActive.value = false;
    _screenStatus.value = 'Switching to desktop…';
    _waitForScreen(
      'Could not stop the window share',
      timeout: const Duration(seconds: 8),
    );
    return true;
  }

  @override
  bool get canTouchDesktop =>
      connected && _screenShareActive.value && _monitorShare != null;

  @override
  final ValueNotifier<(double, double)?> desktopCursor =
      ValueNotifier<(double, double)?>(null);

  bool _screenRequested = false;
  @override
  bool get screenRequested => _screenRequested;
  bool _screenSourceApproved = false;
  int _screenGeneration = 0;
  String _iceState = 'new';
  String _iceGathering = 'new';
  String _connectionState = 'new';
  String _sdpStage = 'not started';
  int _remoteCandidates = 0;
  final _screenStart = Stopwatch();
  int? _firstFrameMs;
  Map<String, Object?> _videoStats = {};
  bool _samplingVideo = false;
  final _screenStatus = ValueNotifier<String>('Request live screen');
  final ValueNotifier<bool> _screenShareActive = ValueNotifier(false);
  final ValueNotifier<bool> _presentationLaser = ValueNotifier(false);
  final Map<String, Completer<bool>> _pendingPowerResults = {};
  final Map<String, Completer<bool>> _pendingPresentationResults = {};
  StreamSubscription<dynamic>? _signalSubscription;
  Timer? _heartbeat;
  Timer? _iceRecoveryTimer;
  bool _iceRestartInFlight = false;
  int _iceRestartCount = 0;
  DateTime? _iceRecoveryStarted;
  Stopwatch? _ping;
  Future<void> _signalWork = Future<void>.value();
  Future<void> _reliableWork = Future<void>.value();
  int _reliableQueue = 0;
  int _generated = 0;
  int _sent = 0;
  int _coalesced = 0;
  int _dropped = 0;
  int _motionSequence = 0;
  int _interruptions = 0;
  double? _serverApplyMs;
  DateTime? _pongAt;
  bool _closed = false;
  bool _authorized = false;
  int _inputEpoch = 0;
  void _suspendControl() {
    if (!_authorized || _iceRecoveryStarted != null) return;
    _inputEpoch++;
    for (final pending in [
      ..._pendingPowerResults.values,
      ..._pendingPresentationResults.values,
    ]) {
      if (!pending.isCompleted) pending.complete(false);
    }
    _pendingPowerResults.clear();
    _pendingPresentationResults.clear();
    _presentationLaser.value = false;
    _resetScreen('Request live screen');
    onLinkEvent?.call(LinkEvent.suspended);
  }

  final HostProofGate _hostProof = HostProofGate();
  String _roomId = '';
  final String _correlationId = List<int>.generate(
    8,
    (_) => Random.secure().nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  String? _signalingOrigin;
  String? _roomToken;
  bool _updatingLocalDescription = false;
  bool _localDescriptionSent = false;

  @override
  bool get connected =>
      !_closed &&
      _authorized &&
      _iceRecoveryStarted == null &&
      hasRecentControlResponse(DateTime.now(), _pongAt) &&
      _input?.state == RTCDataChannelState.RTCDataChannelOpen;

  @override
  bool get supportsSleep => true;

  @override
  bool get supportsScreenShare => true;

  @override
  RTCVideoRenderer? get screenRenderer => _screenRenderer;

  @override
  ValueListenable<String> get screenStatus => _screenStatus;

  @override
  ValueListenable<bool> get screenShareActive => _screenShareActive;

  @override
  ValueListenable<bool> get presentationLaser => _presentationLaser;

  @override
  Future<bool> requestSleep() async {
    if (!connected) return false;
    final requestId = List<int>.generate(
      16,
      (_) => Random.secure().nextInt(256),
    ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    final result = Completer<bool>();
    _pendingPowerResults[requestId] = result;
    if (!send('sleep', {'requestId': requestId})) {
      _pendingPowerResults.remove(requestId);
      return false;
    }
    try {
      return await result.future.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      return false;
    } finally {
      _pendingPowerResults.remove(requestId);
    }
  }

  @override
  Map<String, Object?> get diagnostics {
    final sorted = List<double>.of(_rtts)..sort();
    double p(double f) =>
        sorted.isEmpty ? 0 : sorted[((sorted.length - 1) * f).round()];
    return {
      'correlationId': _correlationId,
      'transport': 'WebRTC (${_path ?? 'negotiating'})',
      'connected': connected,
      'video': _screenStatus.value,
      'videoFramesDecoded': _videoLiveness.lastFrames,
      'firstFrameMs': _firstFrameMs,
      ..._videoStats,
      'ice': _iceState,
      'iceGathering': _iceGathering,
      'connection': _connectionState,
      'iceRestarts': _iceRestartCount,
      'relayOnly': _forceRelay,
      'sdp': _sdpStage,
      'remoteCandidates': _remoteCandidates,
      'videoTrack': _remoteScreenTrack != null,
      'rendererReady': _screenRenderer != null,
      'motionChannel': _motion?.state?.name,
      'pointerGenerated': _generated,
      'pointerSent': _sent,
      'pointerCoalesced': _coalesced,
      'pointerDropped': _dropped,
      'queueDepth': _reliableQueue,
      'serverReceived': null,
      'serverMovesReceived': null,
      'rttMedianMs': p(.5),
      'rttP95Ms': p(.95),
      'rttMaxMs': sorted.isEmpty ? 0 : sorted.last,
      ...timingSummary,
      'serverApplyMs': _serverApplyMs,
      'interruptions': _interruptions,
    };
  }

  String? _path;

  @override
  void recordPointerSample() => _generated++;

  @override
  double? get lastRtt => _rtts.lastOrNull;
  @override
  int? get pendingPingMs => _ping?.elapsedMilliseconds;

  @override
  void recordPointerFrame({required int coalesced, required bool sent}) {
    _coalesced += coalesced;
    if (sent) {
      _sent++;
    } else {
      _dropped++;
    }
  }

  Future<Map<String, dynamic>> _request(
    String origin,
    String path, {
    String? bearer,
    Object? body,
    String method = 'POST',
    Duration? budget,
  }) async {
    if (_closed) throw StateError('Remote connection was closed.');
    const stageTimeout = Duration(seconds: 8);
    final requestClock = budget == null ? null : (Stopwatch()..start());
    Duration timeLeft() {
      if (budget == null) return stageTimeout;
      final remaining = budget - requestClock!.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('HTTPS request');
      return remaining < stageTimeout ? remaining : stageTimeout;
    }

    final category = path.contains('/signal-ticket')
        ? 'signal_ticket'
        : path.endsWith('/ice')
        ? 'ice_config'
        : path.endsWith('/join')
        ? 'room_join'
        : path.contains('/phone/challenge')
        ? 'phone_challenge'
        : path.contains('/phone/complete')
        ? 'phone_proof'
        : path.endsWith('/presence')
        ? 'pc_presence'
        : path.contains('/connections/')
        ? 'connection_request'
        : 'other';
    _trace('http_start $category');
    _diagnosticStage = 'http_$category';
    final open = _http.openUrl(method, Uri.parse(origin).resolve(path));
    late final HttpClientRequest request;
    try {
      request = await open.timeout(timeLeft());
    } on TimeoutException {
      unawaited(
        open.then<void>(
          (lateRequest) => lateRequest.abort(),
          onError: (Object _) {},
        ),
      );
      rethrow;
    }
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (bearer != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    late final HttpClientResponse response;
    late final String content;
    try {
      final headersTimeout = timeLeft();
      response = await request.close().timeout(headersTimeout);
      _trace('http_response $category ${response.statusCode}');
      _diagnosticStage = 'http_$category';
      final bodyTimeout = timeLeft();
      content = await utf8.decoder.bind(response).join().timeout(bodyTimeout);
    } on TimeoutException {
      request.abort();
      rethrow;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('$path returned HTTP ${response.statusCode}.');
    }
    if (content.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(content);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid signaling response.');
    }
    return decoded;
  }

  Future<void> connect() async {
    _ready.future.ignore(); // Transport callbacks can fail before setup awaits readiness.
    onDiagnostic?.call('attempt_id', _correlationId);
    try {
      await _connect();
    } catch (error) {
      _traceFailure(error);
      await _captureIceSummary();
      rethrow;
    }
  }

  Future<void> _connect() async {
    _trace('remote_start');
    final origin = device.remoteOrigin;
    final pcId = device.remotePcId;
    final pcKey = device.remotePcKey;
    if (origin == null || pcId == null || pcKey == null) {
      throw StateError(
        'This saved PC has no RemoteLink internet identity. Pair it again from an updated Windows tray.',
      );
    }
    final base = Uri.tryParse(origin);
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        !RegExp(r'^[A-Fa-f0-9]{32}$').hasMatch(pcId)) {
      throw const FormatException(
        'Saved RemoteLink service information is invalid.',
      );
    }
    onStatus('Authenticating with RemoteLink…');
    final phoneCredential = await _authenticatePhone(origin, pcId, device.id);
    _trace('phone_authenticated');
    _trace('presence_started');
    onStatus('Checking whether your PC is available…');
    await _waitForPcPresence(origin, pcId, phoneCredential);
    _trace('presence_online');
    final created = await _request(
      origin,
      '/v1/connections/$pcId',
      bearer: phoneCredential,
    );
    final requestId = created['id'];
    if (requestId is! String ||
        !RegExp(r'^[A-Fa-f0-9]{32}$').hasMatch(requestId)) {
      throw const FormatException(
        'Signaling returned an invalid connection request.',
      );
    }
    onStatus('Waiting for your PC…');
    onDiagnostic?.call('attempt_id', _traceId(requestId));
    _trace('pc_request_created');
    Map<String, dynamic>? session;
    final wait = Stopwatch()..start();
    for (
      var i = 0;
      i < 80 && !_closed && wait.elapsed < const Duration(seconds: 40);
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final pending = await _request(
        origin,
        '/v1/connections/$pcId/$requestId',
        bearer: phoneCredential,
        method: 'GET',
      );
      _trace('pc_request_${pending['state'] ?? 'unknown'}');
      if (pending['state'] == 'ready') {
        session = pending;
        break;
      }
    }
    if (_closed) return;
    if (session == null) {
      _trace('pc_request_timeout');
      throw StateError(
        'The PC did not answer within 40 seconds. Check that it is awake and RemoteLink is running.',
      );
    }
    final room = session['roomId'];
    _trace('pc_room_ready');
    final invitation = session['invitation'];
    if (room is! String ||
        !RegExp(r'^[A-Fa-f0-9]{32}$').hasMatch(room) ||
        invitation is! String ||
        !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(invitation)) {
      throw const FormatException(
        'Signaling returned an invalid WebRTC session.',
      );
    }
    _roomId = room;
    onDiagnostic?.call('room_trace', _traceId(room));
    final joined = await _request(
      origin,
      '/v1/rooms/$room/join',
      bearer: invitation,
    );
    final token = joined['phoneToken'];
    _trace('room_join_complete');
    if (token is! String || !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(token)) {
      throw const FormatException(
        'Signaling returned an invalid session token.',
      );
    }
    onStatus('Negotiating secure WebRTC connection…');
    await _negotiate(origin, token);
    _trace('offer_dispatched');
    await _ready.future.timeout(const Duration(seconds: 30));
    _heartbeat = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_closed) return;
      if (_screenSourceApproved) unawaited(_sampleVideo());
      if (_iceRecoveryStarted == null &&
          _pongAt != null &&
          DateTime.now().difference(_pongAt!) > const Duration(seconds: 12)) {
        _declareInterruption();
        onStatus('Remote PC stopped responding. Reconnect when it is online.');
        unawaited(close());
      } else if (_ping == null && send('ping')) {
        _ping = Stopwatch()..start();
      }
    });
    _path = await _captureIceSummary();
    onDiagnostic?.call('selected_route', _path ?? 'unknown');
    onStatus('Connected remotely to ${device.name}.');
  }

  /// A signaling restart clears its in-memory presence table. The Windows
  /// tray republishes presence on its 10-second heartbeat, so one immediate
  /// `online: false` response is not enough to conclude that the PC is offline.
  /// Retry only this idempotent authenticated GET; never retry enrollment,
  /// connection creation, approvals, or other state-changing requests.
  Future<void> _waitForPcPresence(
    String origin,
    String pcId,
    String phoneCredential,
  ) async {
    const deadline = Duration(seconds: 36);
    const backoffSeconds = [1, 2, 4, 6];
    final elapsed = Stopwatch()..start();
    Object? lastTransientError;
    var attempt = 0;

    while (!_closed && elapsed.elapsed < deadline) {
      _diagnosticStage = 'presence';
      try {
        final presence = await _request(
          origin,
          '/v1/devices/pc/$pcId/presence',
          bearer: phoneCredential,
          method: 'GET',
          budget: deadline - elapsed.elapsed,
        );
        if (presence['online'] == true) return;
        // A valid offline response supersedes an earlier transient network
        // error and allows time for the PC's heartbeat to repopulate presence.
        lastTransientError = null;
      } catch (error) {
        final status = connectionHttpStatus(error);
        final retryable =
            error is SocketException ||
            error is TimeoutException ||
            (error is HttpException &&
                (status == 502 || status == 503 || status == 504));
        if (!retryable) rethrow;
        lastTransientError = error;
      }

      if (_closed || elapsed.elapsed >= deadline) break;
      onStatus('Waiting for your PC to reconnect…');
      _trace('presence_wait');
      final baseSeconds =
          backoffSeconds[attempt < backoffSeconds.length
              ? attempt
              : backoffSeconds.length - 1];
      attempt++;
      final jitter = 0.8 + Random.secure().nextDouble() * 0.4;
      var delay = Duration(milliseconds: (baseSeconds * jitter * 1000).round());
      final remaining = deadline - elapsed.elapsed;
      if (delay > remaining) delay = remaining;
      await Future<void>.delayed(delay);
    }

    if (_closed) throw StateError('Remote connection was closed.');
    _diagnosticStage = 'http_pc_presence';
    if (lastTransientError != null) throw lastTransientError;
    _trace('presence_offline');
    throw RemoteConnectFailure.offline;
  }

  Future<String> _authenticatePhone(
    String origin,
    String pcId,
    String phoneId,
  ) async {
    final challenge = await _request(
      origin,
      '/v1/devices/phone/challenge',
      body: device.phoneChallengeBody(),
    );
    final nonce = challenge['nonce'];
    if (nonce is! String || !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(nonce)) {
      throw const FormatException(
        'Remote service returned an invalid authentication challenge.',
      );
    }
    final transcript = 'remotelink-phone-enroll-v1\n$pcId:$phoneId\n$nonce';
    final signature = await PhoneDeviceIdentity.signChallenge(
      device.privateScalarHex,
      transcript,
    );
    final result = await _request(
      origin,
      '/v1/devices/phone/complete',
      body: {
        'pcId': pcId,
        'deviceId': phoneId,
        'nonce': nonce,
        'signature': signature,
      },
    );
    final credential = result['credential'];
    if (credential is! String ||
        !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(credential)) {
      throw const FormatException(
        'Remote service returned invalid session credentials.',
      );
    }
    return credential;
  }

  Future<void> _negotiate(String origin, String token) async {
    _signalingOrigin = origin;
    _roomToken = token;
    final roomPath = '/v1/rooms/$_roomId';
    final ice = await _request(
      origin,
      '$roomPath/ice',
      bearer: token,
      method: 'GET',
    );
    final servers = ice['iceServers'];
    if (servers is! List) {
      throw const FormatException(
        'Remote service returned no ICE configuration.',
      );
    }
    _trace('ice_configuration_received ${servers.length}');
    final hasRelay = servers.whereType<Map>().any((server) {
      final urls = server['urls'];
      return (urls is List ? urls : [urls]).whereType<String>().any(
        (url) => url.startsWith('turn:') || url.startsWith('turns:'),
      );
    });
    final pending = !hasRelay && ice['relayPending'] == true;
    _trace(
      hasRelay
          ? 'relay_available'
          : pending
          ? 'relay_pending'
          : 'direct_only',
    );
    if (_forceRelay && pending) throw RemoteConnectFailure.relayStarting;
    if (_forceRelay && !hasRelay) {
      throw StateError('Relay testing requires a configured TURN service.');
    }
    final ticketResponse = await _request(
      origin,
      '$roomPath/signal-ticket',
      bearer: token,
    );
    final ticket = ticketResponse['ticket'];
    if (ticket is! String || ticket.isEmpty) {
      throw const FormatException(
        'Remote service returned no signaling ticket.',
      );
    }
    final peer = await createPeerConnection({
      'iceServers': remoteIceServers(servers, relayOnly: _forceRelay),
      'sdpSemantics': 'unified-plan',
      if (_forceRelay) 'iceTransportPolicy': 'relay',
    });
    _trace('peer_created');
    if (_closed) {
      await peer.dispose();
      throw StateError('Connection cancelled.');
    }
    _peer = peer;
    final renderer = RTCVideoRenderer();
    await renderer.initialize();
    if (_closed) {
      await renderer.dispose();
      throw StateError('Connection cancelled.');
    }
    _screenRenderer = renderer;
    renderer.onFirstFrameRendered = () {
      if (_closed || !_screenSourceApproved || renderer.srcObject == null) {
        return;
      }
      _screenDeadline?.cancel();
      _screenShareActive.value = true;
      _firstFrameMs = _screenStart.elapsedMilliseconds;
      _screenStatus.value = 'Live desktop';
    };
    peer.onIceConnectionState = (state) {
      _iceState = state.name;
      _trace('ice_state ${state.name}');
    };
    peer.onIceGatheringState = (state) {
      _iceGathering = state.name;
      _trace('ice_gathering ${state.name}');
    };
    peer.onTrack = (event) {
      if (event.track.kind != 'video' || _closed) return;
      _remoteScreenTrack = event.track;
      _remoteScreenStream = event.streams.firstOrNull;
      event.track.onEnded = () {
        if (!_closed && identical(_remoteScreenTrack, event.track)) {
          _remoteScreenTrack = null;
          _remoteScreenStream = null;
          _resetScreen('Desktop video track ended');
        }
      };
      if (_screenSourceApproved) unawaited(_attachScreen());
    };
    await peer.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    final reliable = await peer.createDataChannel(
      'remotelink.v1',
      RTCDataChannelInit()..ordered = true,
    );
    final motion = await peer.createDataChannel(
      'remotelink.motion.v1',
      RTCDataChannelInit()
        ..ordered = false
        // flutter_webrtc maps maxRetransmits reliably on Android; the old
        // maxRetransmitTime field was ignored and the host rejected the channel.
        ..maxRetransmits = 0,
    );
    _input = reliable;
    _motion = motion;
    _attach(reliable, true);
    _attach(motion, false);
    peer.onConnectionState = (state) {
      _connectionState = state.name;
      if (_closed) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        final recovering = _iceRecoveryStarted != null;
        _iceRecoveryTimer?.cancel();
        _iceRecoveryTimer = null;
        _iceRecoveryStarted = null;
        _iceRestartCount = 0;
        _pongAt = DateTime.now();
        _ping = null;
        if (recovering && connected) onLinkEvent?.call(LinkEvent.restored);
        return;
      }
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        _suspendControl();
        _iceRecoveryStarted ??= DateTime.now();
        _iceRecoveryTimer?.cancel();
        _iceRecoveryTimer = Timer(
          const Duration(seconds: 5),
          () => unawaited(_tryIceRestart()),
        );
        return;
      }
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        if (!_ready.isCompleted) {
          _trace('peer_path_failed');
          _ready.completeError(
            !hasRelay &&
                    peer.iceConnectionState ==
                        RTCIceConnectionState.RTCIceConnectionStateFailed
                ? (pending
                      ? RemoteConnectFailure.relayStarting
                      : RemoteConnectFailure.noRelay)
                : RemoteConnectFailure.peerPath,
          );
          return;
        }
        _suspendControl();
        _iceRecoveryStarted ??= DateTime.now();
        unawaited(_tryIceRestart());
      }
    };
    final socketUri = baseUri(
      origin,
      '$roomPath/signal',
    ).replace(scheme: 'wss');
    _trace('websocket_connecting');
    final opening = WebSocket.connect(
      socketUri.toString(),
      protocols: ['remotelink.signal.v1', 'ticket.$ticket'],
      headers: {'Origin': Uri.parse(origin).origin},
    );
    final opened = await opening.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        unawaited(
          opening
              .then<void>((lateSocket) async {
                await lateSocket.close();
              })
              .catchError((Object _) {}),
        );
        throw TimeoutException('Signaling socket timed out.');
      },
    );
    if (_closed) {
      await opened.close();
      throw StateError('Connection cancelled.');
    }
    _signal = opened;
    _trace('websocket_connected');
    peer.onIceCandidate = (candidate) {
      final map = candidate.toMap() as Map<String, dynamic>;
      if (candidate.candidate == null) return;
      if (!_localDescriptionSent || _updatingLocalDescription) {
        if (_pendingLocalCandidates.length < 64) {
          _pendingLocalCandidates.add(map);
        }
      } else {
        _sendSignal({'type': 'candidate', 'candidate': map});
      }
    };
    _signalSubscription = _signal!.listen(
      (data) {
        _signalWork = _signalWork.then((_) => _handleSignal(data)).catchError((
          Object error,
        ) {
          _traceFailure(error);
          if (!_ready.isCompleted) _ready.completeError(error);
          onStatus('Remote signaling message was rejected.');
        });
      },
      onError: (Object error) {
        if (_closed) return;
        _traceFailure(error);
        if (connected) {
          // The authenticated input/media path is independent of signaling.
          // A stable negotiated video slot can still replace its capture track.
          return;
        }
        if (!_ready.isCompleted) _ready.completeError(error);
        onStatus('Remote signaling connection failed.');
      },
      onDone: () {
        _trace('websocket_closed');
        if (!_closed && !_ready.isCompleted) {
          _ready.completeError(StateError('Remote signaling closed.'));
        }
      },
    );
    _trace('offer_create_started');
    final offer = await peer.createOffer();
    _trace('offer_created');
    _sdpStage = "offer created";
    _updatingLocalDescription = true;
    await peer.setLocalDescription(offer);
    _trace('local_description_set');
    await _sendLocalDescription();
    _trace('offer_sent');
  }

  Uri baseUri(String origin, String path) => Uri.parse(origin).resolve(path);

  String _traceId(String id) => SHA256Digest()
      .process(utf8.encode(id.toLowerCase()))
      .take(8)
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();

  void _sendSignal(Map<String, Object?> message) {
    final socket = _signal;
    if (!_closed && socket?.readyState == WebSocket.open) {
      socket!.add(jsonEncode(message));
    }
  }

  Future<void> _refreshIceConfiguration(RTCPeerConnection peer) async {
    final origin = _signalingOrigin;
    final token = _roomToken;
    if (origin == null || token == null) return;
    try {
      final ice = await _request(
        origin,
        '/v1/rooms/$_roomId/ice',
        bearer: token,
        method: 'GET',
      );
      final servers = ice['iceServers'];
      if (servers is! List) return;
      await peer.setConfiguration({
        'iceServers': remoteIceServers(servers, relayOnly: _forceRelay),
        if (_forceRelay) 'iceTransportPolicy': 'relay',
      });
    } catch (_) {
      // An ICE restart can still succeed with the existing direct path. A
      // failed credential refresh must not tear down authorized control.
    }
  }

  Future<void> _tryIceRestart() async {
    if (_closed || _iceRestartInFlight) return;
    final peer = _peer;
    final socket = _signal;
    if (peer == null || socket?.readyState != WebSocket.open) {
      _declareInterruption();
      return;
    }
    final started = _iceRecoveryStarted;
    if (_iceRestartCount >= 2 ||
        (started != null &&
            DateTime.now().difference(started) > const Duration(seconds: 25))) {
      _declareInterruption();
      return;
    }
    _iceRestartInFlight = true;
    _iceRestartCount++;
    try {
      _pendingLocalCandidates.clear();
      onStatus('Reconnecting the secure media path…');
      await _refreshIceConfiguration(peer);
      await peer.restartIce();
      final offer = await peer.createOffer();
      _updatingLocalDescription = true;
      await peer.setLocalDescription(offer);
      await _sendLocalDescription();
      _iceRecoveryTimer?.cancel();
      _iceRecoveryTimer = Timer(const Duration(seconds: 10), () {
        if (!_closed &&
            _peer?.connectionState !=
                RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _declareInterruption();
        }
      });
    } catch (_) {
      _declareInterruption();
    } finally {
      _iceRestartInFlight = false;
    }
  }

  void _declareInterruption() {
    if (_closed) return;
    _interruptions++;
    _iceRecoveryTimer?.cancel();
    _iceRecoveryTimer = null;
    _iceRecoveryStarted = null;
    _authorized = false;
    _inputEpoch++;
    onLinkEvent?.call(LinkEvent.lost);
    onStatus('Remote WebRTC connection was interrupted.');
  }

  Future<void> _handleSignal(dynamic raw) async {
    if (_closed) return;
    final message = jsonDecode(raw as String) as Map<String, dynamic>;
    if (message['type'] == 'description') {
      final description = message['description'] as Map<String, dynamic>;
      await _peer!.setRemoteDescription(
        RTCSessionDescription(
          description['sdp'] as String,
          description['type'] as String,
        ),
      );
      _trace('remote_description_${description['type']}');
      _sdpStage = description['type'] == 'offer'
          ? 'offer accepted'
          : 'answer accepted';
      if (description['type'] == 'offer') {
        _updatingLocalDescription = true;
        final answer = await _peer!.createAnswer();
        await _peer!.setLocalDescription(answer);
        await _sendLocalDescription();
      }
      for (final candidate in _earlyCandidates.toList()) {
        await _peer!.addCandidate(candidate);
        _remoteCandidates++;
      }
      _earlyCandidates.clear();
    } else if (message['type'] == 'candidate') {
      final candidate = message['candidate'] as Map<String, dynamic>;
      final parsed = RTCIceCandidate(
        candidate['candidate'] as String?,
        candidate['sdpMid'] as String?,
        (candidate['sdpMLineIndex'] as num?)?.toInt(),
      );
      if (await _peer!.getRemoteDescription() == null) {
        if (_earlyCandidates.length < 64) _earlyCandidates.add(parsed);
      } else {
        await _peer!.addCandidate(parsed);
        _remoteCandidates++;
      }
    }
  }

  Future<void> _sendLocalDescription() async {
    final local = await _peer!.getLocalDescription();
    if (local == null) {
      throw StateError('Could not create a WebRTC description.');
    }
    _sendSignal({'type': 'description', 'description': local.toMap()});
    _trace('local_description_sent_${local.type}');
    _localDescriptionSent = true;
    _updatingLocalDescription = false;
    for (final candidate in _pendingLocalCandidates.toList()) {
      _sendSignal({'type': 'candidate', 'candidate': candidate});
    }
    _pendingLocalCandidates.clear();
  }

  void _attach(RTCDataChannel channel, bool reliable) {
    channel.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen &&
          reliable &&
          !_inputReady.isCompleted) {
        _inputReady.complete();
        _trace('control_channel_open');
      }
      if (reliable &&
          state == RTCDataChannelState.RTCDataChannelClosed &&
          !_closed) {
        _declareInterruption();
      }
    };
    channel.onMessage = (message) {
      if (!reliable || message.isBinary || _closed) return;
      try {
        final decoded = jsonDecode(message.text) as Map<String, dynamic>;
        if (decoded['v'] != 1) return;
        if (decoded['type'] == 'challenge') {
          if (_authorized) return;
          final nonce = decoded['nonce'];
          if (nonce is! String ||
              !_hostProof.offerChallenge(nonce, DateTime.now())) {
            _failAuthentication(
              'The PC sent an invalid or replayed identity proof.',
            );
            return;
          }
          onStatus('Verifying the Windows PC identity…');
          unawaited(_answerChallenge(channel, decoded));
        } else if (decoded['type'] == 'ready') {
          if (_authorized) return;
          final nonce = decoded['nonce'];
          if (nonce is! String ||
              !_hostProof.acceptReady(nonce, DateTime.now())) {
            _failAuthentication(
              'The PC did not prove its identity for this session. Reconnect and try again.',
            );
            return;
          }
          supportsRecenter = decoded['recenter'] == true;
          _supportsDrag = decoded['drag'] == true;
          _authorized = true;
          _pongAt = DateTime.now();
          if (!_ready.isCompleted) _ready.complete();
        } else if (decoded['type'] == 'pong') {
          _pongAt = DateTime.now();
          if (_ping != null) {
            _rtts.add(_ping!.elapsedMicroseconds / 1000);
            if (_rtts.length > 120) _rtts.removeAt(0);
            _ping = null;
          }
          if (decoded['serverApplyMs'] is num) {
            _serverApplyMs = (decoded['serverApplyMs'] as num).toDouble();
          }
        } else if (decoded['type'] == 'cursor' &&
            _authorized &&
            _screenSourceApproved &&
            _monitorShare != null &&
            decoded['share'] == _monitorShare) {
          final x = decoded['x'], y = decoded['y'];
          if (x is num && y is num && x >= 0 && x <= 1 && y >= 0 && y <= 1) {
            desktopCursor.value = (x.toDouble(), y.toDouble());
          }
        } else if (decoded['type'] == 'screen-share-started' && _authorized) {
          if (!connected || !_screenRequested || _switchingToDesktop) return;
          _captureSource = decoded['source'] as String?;
          final share = decoded['share'];
          _monitorShare =
              (_captureSource == null || _captureSource == 'monitor') &&
                  share is String &&
                  RegExp(r'^[a-f0-9]{32}$').hasMatch(share)
              ? share
              : null;
          _screenSourceApproved = true;
          _screenStatus.value = 'Waiting for the first desktop frame…';
          _waitForScreen('No video frames arrived from Windows');
          unawaited(_attachScreen());
        } else if (decoded['type'] == 'screen-share-stopped' && _authorized) {
          final switchSource = _switchingToDesktop;
          _resetScreen('Request live screen');
          if (switchSource && !requestScreenShare()) {
            _screenStatus.value = 'Could not reach Windows · retry';
          }
        } else if (decoded['type'] == 'screen-share-unavailable' &&
            _authorized) {
          _resetScreen(switch (decoded['reason']) {
            'need-monitor' => 'Choose Entire Screen on Windows · retry',
            'need-window' => 'Select one app window on Windows · retry',
            'unknown' => 'Check Edge WebView2 on the PC · retry',
            _ => 'Windows could not start capture · retry',
          });
        } else if (decoded['type'] == 'power-result') {
          final id = decoded['requestId'];
          if (id is String && decoded['status'] is String) {
            _pendingPowerResults
                .remove(id)
                ?.complete(decoded['status'] == 'accepted');
          }
        } else if (decoded['type'] == 'present-result') {
          final rejectedId = decoded['requestId'];
          if (!connected ||
              !_pendingPresentationResults.containsKey(rejectedId)) {
            return;
          }
          if (rejectedId is String && decoded['status'] == 'rejected') {
            _pendingPresentationResults
                .remove(rejectedId)
                ?.completeError(
                  StateError(
                    decoded['error'] is String
                        ? decoded['error'] as String
                        : 'PowerPoint could not perform that action.',
                  ),
                );
          }
          if (decoded['laser'] is bool) {
            _presentationLaser.value = decoded['laser'] as bool;
          }
          final id = decoded['requestId'];
          if (id is String) {
            _pendingPresentationResults
                .remove(id)
                ?.complete(decoded['status'] == 'accepted');
          }
          if (decoded['status'] == 'rejected' && decoded['error'] is String) {
            onStatus(decoded['error'] as String);
          }
        }
      } on FormatException {
        onStatus('PC sent an invalid control message.');
      }
    };
  }

  Future<void> _answerChallenge(
    RTCDataChannel channel,
    Map<String, dynamic> challenge,
  ) async {
    try {
      if (challenge['nonce'] is! String ||
          !RegExp(r'^[A-Fa-f0-9]{64}$')
              .hasMatch(challenge['nonce'] as String) ||
          challenge['signature'] is! String) {
        throw const FormatException('Invalid PC identity proof.');
      }
      await _inputReady.future.timeout(const Duration(seconds: 10));
      final local = await _peer!.getLocalDescription();
      final remote = await _peer!.getRemoteDescription();
      if (local?.sdp == null || remote?.sdp == null) {
        throw const FormatException('Missing WebRTC identity fingerprints.');
      }
      final hostFingerprint = _fingerprint(remote!.sdp!);
      final phoneFingerprint = _fingerprint(local!.sdp!);
      final code = _approvalCode(_roomId, hostFingerprint, phoneFingerprint);
      final nonce = challenge['nonce'] as String;
      final transcript = 'remotelink-host-v1\n$_roomId\n$code\n$nonce';
      if (!HostProofVerifier.verify(
        publicKey: device.remotePcKey!,
        transcript: transcript,
        signature: challenge['signature'] as String,
      )) {
        throw const FormatException(
          'The PC identity proof did not match the QR.',
        );
      }
      if (!_hostProof.markVerified(nonce, DateTime.now())) {
        throw const FormatException(
          'The PC identity proof was stale or replayed.',
        );
      }
      final phoneTranscript = 'remotelink-phone-v1\n$_roomId\n$code\n$nonce';
      final signature = await PhoneDeviceIdentity.signChallenge(
        device.privateScalarHex,
        phoneTranscript,
      );
      final proof = jsonEncode({
        'deviceId': device.id,
        'publicKey': _phonePublicKeyFromStored(),
        'signature': signature,
      });
      await channel.send(RTCDataChannelMessage('proof:$proof'));
    } catch (error) {
      _hostProof.reset();
      if (!_ready.isCompleted) _ready.completeError(error);
      onStatus('Remote device verification failed: $error');
    }
  }

  void _failAuthentication(String message) {
    _hostProof.reset();
    _authorized = false;
    onStatus(message);
    if (!_ready.isCompleted) _ready.completeError(StateError(message));
  }

  String _phonePublicKeyFromStored() => device.effectivePhonePublicKey;

  String _fingerprint(String sdp) {
    final values = RegExp(
      r'^a=fingerprint:sha-256 ((?:[a-f0-9]{2}:){31}[a-f0-9]{2})\r?$',
      caseSensitive: false,
      multiLine: true,
    ).allMatches(sdp).map((m) => m[1]!.toUpperCase()).toSet();
    if (values.length != 1) {
      throw const FormatException('Expected one WebRTC identity fingerprint.');
    }
    return values.single;
  }

  String _approvalCode(String room, String host, String phone) {
    final bytes = SHA256Digest().process(
      Uint8List.fromList(
        utf8.encode('remotelink-control-v1\n$room\n$host\n$phone'),
      ),
    );
    final hex = bytes
        .take(10)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    return RegExp(r'.{1,4}').allMatches(hex).map((m) => m[0]).join('-');
  }

  @override
  bool send(String type, [Map<String, Object?> fields = const {}]) {
    if (!connected) return false;
    if (type == 'move') {
      final motion = _motion;
      final channel = motion?.state == RTCDataChannelState.RTCDataChannelOpen
          ? motion
          : _input;
      if (identical(channel, _input) && _reliableQueue != 0) return false;
      if (channel?.state != RTCDataChannelState.RTCDataChannelOpen ||
          (channel?.bufferedAmount ?? 2048) >= 1024) {
        return false;
      }
      final dx = fields['dx'];
      final dy = fields['dy'];
      if (dx is! int || dy is! int || dx.abs() > 512 || dy.abs() > 512) {
        return false;
      }
      final payload = jsonEncode({
        'v': 1,
        'type': type,
        ...fields,
        'seq': _motionSequence++,
      });
      unawaited(
        channel!.send(RTCDataChannelMessage(payload)).catchError((Object _) {}),
      );
      return true;
    }
    final payload = jsonEncode({
      'v': 1,
      'type': type,
      ...fields,
      if (type == 'recenter') 'seq': _motionSequence++,
    });
    if (_reliableQueue >= 128) return false;
    final epoch = _inputEpoch;
    _reliableQueue++;
    _reliableWork = _reliableWork.catchError((Object _) {}).then((_) async {
      try {
        if (!connected || epoch != _inputEpoch) return;
        await _input!.send(RTCDataChannelMessage(payload));
      } catch (_) {
        // A closing channel must not poison the serialized send queue.
      } finally {
        _reliableQueue--;
      }
    });
    return true;
  }

  @override
  Future<bool> sendPresentation(String action) async {
    if (!connected) return false;
    final id = List<int>.generate(
      16,
      (_) => Random.secure().nextInt(256),
    ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    final result = Completer<bool>();
    _pendingPresentationResults[id] = result;
    if (!send('present', {'action': action, 'requestId': id})) {
      _pendingPresentationResults.remove(id);
      return false;
    }
    try {
      return await result.future.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      return false;
    } finally {
      _pendingPresentationResults.remove(id);
    }
  }

  @override
  void sendLaserPosition(int x, int y) {
    if (_closed || x < 0 || x > 1000 || y < 0 || y > 1000) return;
    // Use the same ordered queue as the laser on/off commands.
    send('laser-position', {'x': x, 'y': y});
  }

  Future<void> _sampleVideo() async {
    if (_samplingVideo || _closed) return;
    final peer = _peer;
    if (peer == null) return;
    _samplingVideo = true;
    final generation = _screenGeneration;
    try {
      final reports = await peer.getStats();
      if (_closed || generation != _screenGeneration) return;
      final video = reports
          .where(
            (report) =>
                report.type == 'inbound-rtp' &&
                (report.values['kind'] ?? report.values['mediaType']) ==
                    'video',
          )
          .firstOrNull;
      if (video == null) return;
      final codec = reports
          .where((report) => report.id == video.values['codecId'])
          .firstOrNull
          ?.values['mimeType'];
      final framesDecoded = video.values['framesDecoded'];
      if (framesDecoded is num &&
          _screenSourceApproved &&
          (_attachedScreenTrack != null ||
              _screenRenderer?.srcObject != null)) {
        final count = framesDecoded.toInt();
        if (!_videoBaselineSet) {
          _videoLiveness.seed(count);
          _videoBaselineSet = true;
        } else {
          final becameLive = _videoLiveness.update(count, DateTime.now());
          if (becameLive) {
            _screenDeadline?.cancel();
            if (!_screenShareActive.value) {
              _screenShareActive.value = true;
              _firstFrameMs ??= _screenStart.elapsedMilliseconds;
              _screenStatus.value = 'Desktop frames received';
            }
          } else if (_videoLiveness.stalled && _screenShareActive.value) {
            // A counter that stops moving is a stalled stream, not proof of
            // playback. Keep the authorized control channel alive.
            _screenShareActive.value = false;
            _screenStatus.value = 'Desktop video stalled · stop and retry';
          }
        }
      }
      _videoStats = {
        for (final key in [
          'framesReceived',
          'framesDecoded',
          'framesDropped',
          'bytesReceived',
          'framesPerSecond',
        ])
          if (video.values[key] is num) key: video.values[key],
        if (codec is String &&
            RegExp(r'^video/[a-zA-Z0-9.-]{1,24}$').hasMatch(codec))
          'codec': codec,
      };
      // RTP counters are diagnostic. A monotonic framesDecoded increase is also
      // a safe fallback when the renderer's first-frame callback is missed; it
      // never marks cumulative counters as live on their own.
    } catch (_) {
      // Optional statistics must never interrupt the authorized peer.
    } finally {
      _samplingVideo = false;
    }
  }

  Future<void> _attachScreen() async {
    final track = _remoteScreenTrack;
    final renderer = _screenRenderer;
    if (_closed ||
        !_authorized ||
        !_screenSourceApproved ||
        track == null ||
        renderer == null) {
      return;
    }
    if (renderer.srcObject != null && identical(_attachedScreenTrack, track)) {
      return;
    }
    final generation = ++_screenGeneration;
    try {
      // A replacement track can arrive without a new screen-share-started
      // frame. Detach the old renderer target so the new track is not ignored.
      if (renderer.srcObject != null) renderer.srcObject = null;
      var stream = _remoteScreenStream;
      if (stream == null) {
        stream = _ownedScreenStream;
        if (stream == null) {
          stream = await createLocalMediaStream('remotelink-desktop');
          if (_closed || generation != _screenGeneration) {
            await stream.dispose();
            return;
          }
          _ownedScreenStream = stream;
        }
      }
      if (!stream.getTracks().any((item) => item.id == track.id)) {
        await stream.addTrack(track);
      }
      if (_closed || generation != _screenGeneration) return;
      await renderer.setSrcObject(stream: stream, trackId: track.id);
      _attachedScreenTrack = track;
    } catch (_) {
      if (!_closed && generation == _screenGeneration) {
        send('screen-share-stop');
        _resetScreen('Could not attach the desktop video track · retry');
      }
    }
  }

  void _waitForScreen(
    String failure, {
    Duration timeout = const Duration(seconds: 25),
  }) {
    _screenDeadline?.cancel();
    _screenDeadline = Timer(timeout, () {
      if (_closed) return;
      send('screen-share-stop');
      _resetScreen('$failure · retry');
    });
  }

  void _resetScreen(String status) {
    _screenRequested = false;
    _screenGeneration++;
    _screenDeadline?.cancel();
    desktopCursor.value = null;
    _monitorShare = null;
    _captureSource = null;
    _switchingToDesktop = false;
    _screenSourceApproved = false;
    _screenRenderer?.srcObject = null;
    _attachedScreenTrack = null;
    _videoLiveness.reset();
    _videoBaselineSet = false;
    _screenShareActive.value = false;
    _screenStatus.value = status;
  }

  @override
  bool requestScreenShare() {
    if (_screenRequested || !send('screen-share-request')) return false;
    _screenRequested = true;
    _firstFrameMs = null;
    _videoStats = {};
    _videoLiveness.reset();
    _videoBaselineSet = false;
    _attachedScreenTrack = null;
    _screenStart
      ..reset()
      ..start();
    _screenStatus.value = 'On PC, choose Share entire desktop → Entire Screen…';
    _waitForScreen(
      'Windows did not start screen sharing',
      timeout: const Duration(minutes: 2),
    );
    return true;
  }

  @override
  bool stopScreenShare() {
    if (!send('screen-share-stop')) return false;
    _resetScreen('Request live screen');
    return true;
  }

  Future<String?> _captureIceSummary() async {
    final peer = _peer;
    if (peer == null) return null;
    try {
      final reports = await peer.getStats().timeout(
        const Duration(milliseconds: 600),
      );
      const types = ['host', 'srflx', 'prflx', 'relay'];
      final byId = {for (final report in reports) report.id: report.values};
      final transport = reports
          .where(
            (report) =>
                report.type == 'transport' &&
                report.values['selectedCandidatePairId'] is String,
          )
          .firstOrNull
          ?.values;
      final pairs = reports.where((report) => report.type == 'candidate-pair');
      final succeeded = pairs.where(
        (report) => report.values['state'] == 'succeeded',
      );
      final nominated = succeeded.where(
        (report) => report.values['nominated'] == true,
      );
      final pair =
          byId[transport?['selectedCandidatePairId']] ??
          (nominated.length == 1 ? nominated.single.values : null);
      final local = byId[pair?['localCandidateId']];
      final remote = byId[pair?['remoteCandidateId']];
      String safe(Object? value, List<String> allowed) =>
          value is String && allowed.contains(value) ? value : 'unknown';
      String counts(String side) => types
          .map(
            (type) => reports
                .where(
                  (report) =>
                      report.type == '$side-candidate' &&
                      report.values['candidateType'] == type,
                )
                .length,
          )
          .join('/');
      String number(Object? value) =>
          value is num && value.isFinite && value >= 0
          ? value.round().toString()
          : 'unknown';
      final localType = safe(local?['candidateType'], types);
      final remoteType = safe(remote?['candidateType'], types);
      final protocol = safe(local?['protocol'], ['udp', 'tcp']);
      final dtls = safe(transport?['dtlsState'], [
        'new',
        'connecting',
        'connected',
        'failed',
        'closed',
      ]);
      final rtt = pair?['currentRoundTripTime'];
      onDiagnostic?.call(
        'ice_summary',
        'host/srflx/prflx/relay local ${counts('local')}, remote ${counts('remote')}; '
            'checks ${succeeded.length}/${pairs.length} succeeded; selected $localType/$remoteType $protocol; '
            'DTLS $dtls; RTT ms ${number(rtt is num ? rtt * 1000 : null)}; '
            'bytes sent/received ${number(pair?['bytesSent'])}/${number(pair?['bytesReceived'])}',
      );
      if (localType == 'relay' || remoteType == 'relay') return 'relay';
      if (localType != 'unknown' && remoteType != 'unknown') return 'direct';
    } catch (_) {}
    return null;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _inputEpoch++;
    _screenRenderer?.srcObject = null;
    desktopCursor.value = null;
    _monitorShare = null;
    _screenShareActive.value = false;
    _authorized = false;
    _hostProof.reset();
    _heartbeat?.cancel();
    _iceRecoveryTimer?.cancel();
    _screenDeadline?.cancel();
    _screenGeneration++;
    _http.close(force: true);
    Future<void> release(Future<dynamic>? operation) async {
      try {
        await operation?.timeout(const Duration(seconds: 2));
      } catch (_) {
        // Continue releasing other resources after a failed transport/plugin.
      }
    }

    await release(_signalSubscription?.cancel());
    await release(_signal?.close());
    await release(_input?.close());
    await release(_motion?.close());
    await release(_peer?.close());
    await release(_screenRenderer?.dispose());
    _screenRenderer = null;
    await release(_ownedScreenStream?.dispose());
    await release(_peer?.dispose());
    desktopCursor.dispose();
    _screenShareActive.dispose();
    _screenStatus.dispose();
    _presentationLaser.dispose();
    for (final result in _pendingPowerResults.values) {
      if (!result.isCompleted) result.complete(false);
    }
    _pendingPowerResults.clear();
    for (final result in _pendingPresentationResults.values) {
      if (!result.isCompleted) result.complete(false);
    }
    _pendingPresentationResults.clear();
    _http.close(force: true);
    if (!_ready.isCompleted) {
      // Teardown can happen before connect() starts awaiting readiness.
      // Existing awaiters still receive the error; an abandoned client does not
      // raise an unhandled asynchronous exception during navigation/disposal.
      _ready.future.ignore();
      _ready.completeError(StateError('Remote session closed.'));
    }
  }
}
