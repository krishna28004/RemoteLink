import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:pointycastle/export.dart';

import 'device_identity.dart';
import 'lan_client.dart';
import 'trusted_pc_store.dart';

/// Native Flutter client for the existing RemoteLink remote-signaling protocol.
/// Device enrollment and signed peer proof happen before controls are enabled.
class RemoteLinkRemoteClient implements RemoteLinkInputClient {
  RemoteLinkRemoteClient(this.device, {required this.onStatus});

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
  final ValueNotifier<bool> _screenShareActive = ValueNotifier(false);
  final Map<String, Completer<bool>> _pendingPowerResults = {};
  StreamSubscription<dynamic>? _signalSubscription;
  Timer? _heartbeat;
  Stopwatch? _ping;
  Future<void> _signalWork = Future<void>.value();
  Future<void> _reliableWork = Future<void>.value();
  int _reliableQueue = 0;
  int _generated = 0;
  int _sent = 0;
  int _coalesced = 0;
  int _dropped = 0;
  int _interruptions = 0;
  double? _serverApplyMs;
  DateTime? _pongAt;
  bool _closed = false;
  bool _authorized = false;
  String _roomId = '';
  bool _updatingLocalDescription = false;
  bool _localDescriptionSent = false;

  @override
  bool get connected =>
      !_closed &&
      _authorized &&
      _input?.state == RTCDataChannelState.RTCDataChannelOpen &&
      _motion?.state == RTCDataChannelState.RTCDataChannelOpen;

  @override
  bool get supportsSleep => true;

  @override
  bool get supportsScreenShare => true;

  @override
  RTCVideoRenderer? get screenRenderer => _screenRenderer;

  @override
  ValueListenable<bool> get screenShareActive => _screenShareActive;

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
      'transport': 'WebRTC (${_path ?? 'negotiating'})',
      'connected': connected,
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
      'frameDelayMedianMs': 0,
      'frameDelayP95Ms': 0,
      'frameDelayMaxMs': 0,
      'serverApplyMs': _serverApplyMs,
      'interruptions': _interruptions,
    };
  }

  String? _path;

  @override
  void recordPointerSample() => _generated++;

  @override
  void recordFrameDelay(double delayMs) {}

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
  }) async {
    if (_closed) throw StateError('Remote connection was closed.');
    final request = await _http
        .openUrl(method, Uri.parse(origin).resolve(path))
        .timeout(const Duration(seconds: 8));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (bearer != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(const Duration(seconds: 8));
    final content = await utf8.decoder
        .bind(response)
        .join()
        .timeout(const Duration(seconds: 8));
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
    final origin = device.remoteOrigin;
    final pcId = device.remotePcId;
    final pcKey = device.remotePcKey;
    if (device.phonePublicKey == null || device.phonePublicKey!.isEmpty) {
      throw StateError(
        'The saved phone identity is incomplete. Pair this phone again.',
      );
    }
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
    final phoneCredential = await _authenticatePhone(
      origin,
      pcId,
      device.id,
      pcKey,
    );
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
    Map<String, dynamic>? session;
    for (var i = 0; i < 80 && !_closed; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final pending = await _request(
        origin,
        '/v1/connections/$pcId/$requestId',
        bearer: phoneCredential,
        method: 'GET',
      );
      if (pending['state'] == 'ready') {
        session = pending;
        break;
      }
    }
    if (_closed) return;
    if (session == null) {
      throw StateError(
        'The PC did not answer. Check that it is awake and RemoteLink is running.',
      );
    }
    final room = session['roomId'];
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
    final joined = await _request(
      origin,
      '/v1/rooms/$room/join',
      bearer: invitation,
    );
    final token = joined['phoneToken'];
    if (token is! String || !RegExp(r'^[A-Fa-f0-9]{64}$').hasMatch(token)) {
      throw const FormatException(
        'Signaling returned an invalid session token.',
      );
    }
    onStatus('Negotiating secure WebRTC connection…');
    await _negotiate(origin, token);
    await _ready.future.timeout(const Duration(seconds: 30));
    _heartbeat = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_closed) return;
      if (_pongAt != null &&
          DateTime.now().difference(_pongAt!) > const Duration(seconds: 12)) {
        _interruptions++;
        onStatus('Remote PC stopped responding. Reconnect when it is online.');
        unawaited(close());
      } else if (_ping == null && send('ping')) {
        _ping = Stopwatch()..start();
      }
    });
    _path = await _selectedPath();
    onStatus('Connected remotely to ${device.name}.');
  }

  Future<String> _authenticatePhone(
    String origin,
    String pcId,
    String phoneId,
    String publicKey,
  ) async {
    final challenge = await _request(
      origin,
      '/v1/devices/phone/challenge',
      body: {'pcId': pcId, 'deviceId': phoneId, 'publicKey': publicKey},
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
      'iceServers': servers,
      'sdpSemantics': 'unified-plan',
    });
    _peer = peer;
    final renderer = RTCVideoRenderer();
    await renderer.initialize();
    _screenRenderer = renderer;
    renderer.onFirstFrameRendered = () {
      if (!_closed && renderer.srcObject != null) {
        _screenShareActive.value = true;
      }
    };
    renderer.onResize = () {
      if (!_closed &&
          renderer.srcObject != null &&
          renderer.videoWidth > 0 &&
          renderer.videoHeight > 0) {
        _screenShareActive.value = true;
      }
    };
    await peer.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    peer.onTrack = (event) {
      if (event.track.kind != 'video' ||
          event.streams.isEmpty ||
          _closed ||
          !_authorized) {
        return;
      }
      renderer.srcObject = event.streams.first;
      event.track.onEnded = () {
        if (_closed) return;
        renderer.srcObject = null;
        _screenShareActive.value = false;
      };
    };
    final reliable = await peer.createDataChannel(
      'remotelink.v1',
      RTCDataChannelInit()..ordered = true,
    );
    final motion = await peer.createDataChannel(
      'remotelink.motion.v1',
      RTCDataChannelInit()
        ..ordered = false
        ..maxRetransmitTime = 100,
    );
    _input = reliable;
    _motion = motion;
    _attach(reliable, true);
    _attach(motion, false);
    peer.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        _interruptions++;
        onStatus('Remote WebRTC connection was interrupted.');
      }
    };
    final socketUri = baseUri(
      origin,
      '$roomPath/signal',
    ).replace(scheme: 'wss');
    _signal = await WebSocket.connect(
      socketUri.toString(),
      protocols: ['remotelink.signal.v1', 'ticket.$ticket'],
      headers: {'Origin': Uri.parse(origin).origin},
    ).timeout(const Duration(seconds: 10));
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
          if (!_ready.isCompleted) _ready.completeError(error);
          onStatus('Remote signaling message was rejected.');
        });
      },
      onError: (Object error) {
        if (!_ready.isCompleted) _ready.completeError(error);
        onStatus('Remote signaling connection failed.');
      },
      onDone: () {
        if (!_closed && !_ready.isCompleted) {
          _ready.completeError(StateError('Remote signaling closed.'));
        }
      },
    );
    final offer = await peer.createOffer();
    _updatingLocalDescription = true;
    await peer.setLocalDescription(offer);
    await _sendLocalDescription();
  }

  Uri baseUri(String origin, String path) => Uri.parse(origin).resolve(path);

  void _sendSignal(Map<String, Object?> message) {
    final socket = _signal;
    if (!_closed && socket?.readyState == WebSocket.open) {
      socket!.add(jsonEncode(message));
    }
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
      if (description['type'] == 'offer') {
        _updatingLocalDescription = true;
        final answer = await _peer!.createAnswer();
        await _peer!.setLocalDescription(answer);
        await _sendLocalDescription();
      }
      for (final candidate in _earlyCandidates.toList()) {
        await _peer!.addCandidate(candidate);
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
      }
    }
  }

  Future<void> _sendLocalDescription() async {
    final local = await _peer!.getLocalDescription();
    if (local == null) {
      throw StateError('Could not create a WebRTC description.');
    }
    _sendSignal({'type': 'description', 'description': local.toMap()});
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
      }
      if (state == RTCDataChannelState.RTCDataChannelClosed && !_closed) {
        _interruptions++;
        onStatus('Remote control channel closed.');
      }
    };
    channel.onMessage = (message) {
      if (!reliable || message.isBinary || _closed) return;
      try {
        final decoded = jsonDecode(message.text) as Map<String, dynamic>;
        if (decoded['v'] != 1) return;
        if (decoded['type'] == 'challenge') {
          onStatus('Verifying the Windows PC identity…');
          unawaited(_answerChallenge(channel, decoded));
        } else if (decoded['type'] == 'ready') {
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
        } else if (decoded['type'] == 'screen-share-stopped' && _authorized) {
          _screenRenderer?.srcObject = null;
          _screenShareActive.value = false;
          onStatus('Desktop sharing stopped.');
        } else if (decoded['type'] == 'screen-share-unavailable' &&
            _authorized) {
          onStatus(
            'Desktop sharing was cancelled or could not start on Windows.',
          );
        } else if (decoded['type'] == 'power-result') {
          final id = decoded['requestId'];
          if (id is String && decoded['status'] is String) {
            _pendingPowerResults
                .remove(id)
                ?.complete(decoded['status'] == 'accepted');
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
      if (!_verifySignature(
        device.remotePcKey!,
        transcript,
        challenge['signature'] as String,
      )) {
        throw const FormatException(
          'The PC identity proof did not match the QR.',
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
      if (!_ready.isCompleted) _ready.completeError(error);
      onStatus('Remote device verification failed: $error');
    }
  }

  String _phonePublicKeyFromStored() => device.phonePublicKey!;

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

  bool _verifySignature(String publicKey, String transcript, String signature) {
    try {
      final spki = base64Decode(publicKey);
      const prefix = [
        0x30,
        0x59,
        0x30,
        0x13,
        0x06,
        0x07,
        0x2A,
        0x86,
        0x48,
        0xCE,
        0x3D,
        0x02,
        0x01,
        0x06,
        0x08,
        0x2A,
        0x86,
        0x48,
        0xCE,
        0x3D,
        0x03,
        0x01,
        0x07,
        0x03,
        0x42,
        0x00,
      ];
      if (spki.length != prefix.length + 65) return false;
      for (var i = 0; i < prefix.length; i++) {
        if (spki[i] != prefix[i]) return false;
      }
      final domain = ECDomainParameters('prime256v1');
      final point = domain.curve.decodePoint(spki.sublist(prefix.length));
      final signer = ECDSASigner(SHA256Digest())
        ..init(
          false,
          PublicKeyParameter<ECPublicKey>(ECPublicKey(point, domain)),
        );
      final raw = base64Decode(signature);
      if (raw.length != 64) return false;
      final r = BigInt.parse(
        raw.take(32).map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        radix: 16,
      );
      final s = BigInt.parse(
        raw.skip(32).map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        radix: 16,
      );
      return signer.verifySignature(utf8.encode(transcript), ECSignature(r, s));
    } catch (_) {
      return false;
    }
  }

  @override
  bool send(String type, [Map<String, Object?> fields = const {}]) {
    if (!connected) return false;
    final payload = jsonEncode({'v': 1, 'type': type, ...fields});
    if (type == 'move') {
      final channel = _motion;
      if (channel?.state != RTCDataChannelState.RTCDataChannelOpen ||
          (channel?.bufferedAmount ?? 2048) >= 1024) {
        return false;
      }
      final dx = fields['dx'];
      final dy = fields['dy'];
      if (dx is! int || dy is! int || dx.abs() > 512 || dy.abs() > 512) {
        return false;
      }
      unawaited(channel!.send(RTCDataChannelMessage(payload)));
      return true;
    }
    if (_reliableQueue >= 128) return false;
    _reliableQueue++;
    _reliableWork = _reliableWork.then((_) async {
      try {
        if (_input?.state != RTCDataChannelState.RTCDataChannelOpen) return;
        await _input!.send(RTCDataChannelMessage(payload));
      } finally {
        _reliableQueue--;
      }
    });
    return true;
  }

  @override
  bool requestScreenShare() => send('screen-share-request');

  @override
  bool stopScreenShare() => send('screen-share-stop');

  Future<String?> _selectedPath() async {
    final peer = _peer;
    if (peer == null) return null;
    try {
      final reports = await peer.getStats();
      for (final report in reports) {
        if (report.type != 'candidate-pair' ||
            report.values['state'] != 'succeeded' ||
            report.values['nominated'] != true) {
          continue;
        }
        final localId = report.values['localCandidateId'];
        final remoteId = report.values['remoteCandidateId'];
        final local = reports.where((item) => item.id == localId).firstOrNull;
        final remote = reports.where((item) => item.id == remoteId).firstOrNull;
        if (local?.values['candidateType'] == 'relay' ||
            remote?.values['candidateType'] == 'relay') {
          return 'relay';
        }
        return 'direct';
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _heartbeat?.cancel();
    await _signalSubscription?.cancel();
    await _signal?.close();
    await _input?.close();
    await _motion?.close();
    await _peer?.close();
    _screenRenderer?.srcObject = null;
    await _screenRenderer?.dispose();
    _screenRenderer = null;
    _screenShareActive.dispose();
    for (final result in _pendingPowerResults.values) {
      if (!result.isCompleted) result.complete(false);
    }
    _pendingPowerResults.clear();
    _http.close(force: true);
    if (!_ready.isCompleted) {
      _ready.completeError(StateError('Remote session closed.'));
    }
  }
}
