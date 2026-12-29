import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'pairing_link.dart';
import 'connection_policy.dart';

abstract interface class RemoteLinkInputClient {
  bool get connected;
  bool get supportsSleep;
  bool get supportsScreenShare;
  RTCVideoRenderer? get screenRenderer;
  ValueListenable<bool> get screenShareActive;
  ValueListenable<String> get screenStatus;
  ValueListenable<bool> get presentationLaser;
  Map<String, Object?> get diagnostics;
  void recordPointerSample();
  void recordFrameDelay(double delayMs);
  void recordPointerFrame({required int coalesced, required bool sent});
  bool send(String type, [Map<String, Object?> fields = const {}]);
  Future<bool> sendPresentation(String action);
  void sendLaserPosition(int x, int y);
  Future<bool> requestSleep();
  bool requestScreenShare();
  bool stopScreenShare();
  Future<void> close();
}

/// Emitted by the actual control transport. Human-readable status is never
/// used to grant or withdraw permission to send.
enum LinkEvent { suspended, restored, lost }

mixin ControlEvents {
  void Function(LinkEvent)? onLinkEvent;
}

abstract interface class ScreenRequestState {
  bool get screenRequested;
}

abstract interface class DesktopControl {
  bool get canTouchDesktop;
  String get desktopHint;
  bool requestEntireDesktop();
  ValueListenable<(double, double)?> get desktopCursor;
}

abstract interface class RecenterCapability {
  bool get supportsRecenter;
}

abstract interface class DragInputCapability implements RemoteLinkInputClient {
  bool get supportsDrag;
}

// Bounded ring. Never shift or sort the list on the pointer dispatch path.
mixin PointerTiming {
  final List<double> _delays = [];
  int _nextDelay = 0;
  double? get lastRtt;
  int? get pendingPingMs;

  void recordFrameDelay(double delayMs) {
    if (_delays.length < 4000) {
      _delays.add(delayMs);
    } else {
      _delays[_nextDelay] = delayMs;
      _nextDelay = (_nextDelay + 1) % 4000;
    }
  }

  Map<String, Object?> get timingSummary {
    final samples = List<double>.of(_delays)..sort();
    double? at(double fraction) => samples.isEmpty
        ? null
        : samples[((samples.length - 1) * fraction).round()];
    return {
      'frameDelayMedianMs': at(.5),
      'frameDelayP95Ms': at(.95),
      'frameDelayMaxMs': at(1),
    };
  }
}

class RemoteLinkLanClient
    with PointerTiming, ControlEvents
    implements DragInputCapability, RecenterCapability {
  @override
  bool supportsRecenter = false;
  bool _supportsDrag = false;
  @override
  bool get supportsDrag => _supportsDrag;
  RemoteLinkLanClient(this.link, {required this.onStatus}) {
    final pinnedRoot = link.trustedCertificatePem;
    _http = HttpClient(
      context: pinnedRoot == null
          ? null
          : (SecurityContext(withTrustedRoots: false)
              ..setTrustedCertificatesBytes(pinnedRoot)),
    );
    _http.connectionTimeout = const Duration(seconds: 6);
  }

  final _screenStatus = ValueNotifier<String>(
    'Desktop video needs a WebRTC connection',
  );
  @override
  ValueListenable<String> get screenStatus => _screenStatus;
  String? remoteFailure;
  final PairingLink link;
  void Function(String) onStatus;
  late final HttpClient _http;
  WebSocket? _socket;
  Timer? _heartbeat;
  String? _pendingCookie;
  String? _session;
  DateTime? _lastPong;
  Stopwatch? _pingTimer;
  final List<double> _rttSamples = [];
  @override
  double? get lastRtt => _rttSamples.lastOrNull;
  @override
  int? get pendingPingMs => _pingTimer?.elapsedMilliseconds;
  final Map<String, Completer<bool>> _pendingPowerResults = {};
  final Map<String, Completer<bool>> _pendingPresentationResults = {};
  final ValueNotifier<bool> _screenShareActive = ValueNotifier(false);
  final ValueNotifier<bool> _presentationLaser = ValueNotifier(false);
  int _pointerGenerated = 0;
  int _pointerSent = 0;
  int _pointerCoalesced = 0;
  int _pointerDropped = 0;
  int? _serverReceived;
  int? _serverMovesReceived;
  double? _serverApplyMs;
  int _connectionInterruptions = 0;
  String _transport = 'Disconnected';
  bool _closed = false;
  bool _readyForInput = false;
  String? pcName;

  static String? computerName(Object? value) {
    if (value is! String) return null;
    final name = value.trim();
    if (name.isEmpty ||
        name.length > 63 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
      return null;
    }
    return name;
  }

  @override
  bool get connected =>
      !_closed &&
      _readyForInput &&
      _socket?.readyState == WebSocket.open &&
      hasRecentControlResponse(DateTime.now(), _lastPong);

  @override
  bool get supportsSleep => true;

  @override
  bool get supportsScreenShare => false;

  @override
  RTCVideoRenderer? get screenRenderer => null;

  @override
  ValueListenable<bool> get screenShareActive => _screenShareActive;

  @override
  ValueListenable<bool> get presentationLaser => _presentationLaser;

  @override
  Map<String, Object?> get diagnostics {
    final samples = List<double>.of(_rttSamples)..sort();
    double percentile(double fraction) => samples.isEmpty
        ? 0
        : samples[((samples.length - 1) * fraction).round()];
    return {
      'transport': _transport,
      'remoteFailure': remoteFailure,
      'connected': connected,
      'pointerGenerated': _pointerGenerated,
      'pointerSent': _pointerSent,
      'pointerCoalesced': _pointerCoalesced,
      'pointerDropped': _pointerDropped,
      'queueDepth': null,
      'serverReceived': _serverReceived,
      'serverMovesReceived': _serverMovesReceived,
      'rttMedianMs': percentile(.5),
      'rttP95Ms': percentile(.95),
      'rttMaxMs': _rttSamples.isEmpty
          ? 0
          : _rttSamples.reduce((a, b) => a > b ? a : b),
      ...timingSummary,
      'serverApplyMs': _serverApplyMs,
      'interruptions': _connectionInterruptions,
    };
  }

  @override
  void recordPointerSample() => _pointerGenerated++;

  @override
  void recordPointerFrame({required int coalesced, required bool sent}) {
    _pointerCoalesced += coalesced;
    if (sent) {
      _pointerSent++;
    } else {
      _pointerDropped++;
    }
  }

  Future<Map<String, dynamic>> _post(
    String path, {
    Map<String, Object?>? body,
    String? cookie,
    String? bearer,
  }) async {
    if (_closed) throw StateError('Connection closed.');
    final request = await _http
        .postUrl(link.origin.resolve(path))
        .timeout(const Duration(seconds: 8));
    request.followRedirects = false;
    request.headers.set('Origin', link.origin.origin);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (cookie != null) request.headers.set(HttpHeaders.cookieHeader, cookie);
    if (bearer != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(const Duration(seconds: 8));
    final text = await utf8.decoder
        .bind(response)
        .join()
        .timeout(const Duration(seconds: 8));
    if (path == '/api/v1/pair' && response.statusCode == 200) {
      final cookies = response.headers[HttpHeaders.setCookieHeader] ?? const [];
      _pendingCookie = cookies
          .where((value) => value.startsWith('remotelink_pending='))
          .firstOrNull
          ?.split(';')
          .first;
      if (_pendingCookie == null) {
        throw const FormatException('PC did not return a pairing cookie.');
      }
    }
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode} from RemoteLink.');
    }
    try {
      return jsonDecode(text) as Map<String, dynamic>;
    } on FormatException {
      throw const FormatException('PC returned an invalid response.');
    }
  }

  Future<String> pair() async {
    onStatus('Requesting approval from your PC…');
    final random = Random.secure();
    final requestId = List<int>.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    Map<String, dynamic>? pending;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        pending = await _post(
          '/api/v1/pair',
          body: {'invitation': link.invitation, 'requestId': requestId},
        );
        break;
      } on TimeoutException {
        if (attempt == 1 || _closed) rethrow;
        onStatus('Pairing response delayed · safely retrying…');
        await Future<void>.delayed(const Duration(milliseconds: 450));
      } on SocketException {
        if (attempt == 1 || _closed) rethrow;
        onStatus('Network interrupted · safely retrying…');
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
    }
    if (pending == null) throw StateError('Pairing request did not complete.');
    final confirmation = pending['confirmation'];
    if (confirmation is! String || confirmation.isEmpty) {
      throw const FormatException('PC did not return a confirmation code.');
    }
    onStatus('Compare code $confirmation on your PC and approve this phone.');
    for (var attempt = 0; attempt < 120 && !_closed; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final status = await _post('/api/v1/pair/status', cookie: _pendingCookie);
      final state = status['state'];
      if (state == 'pending') continue;
      if (state == 'approved' && status['session'] is String) {
        _session = status['session'] as String;
        _pendingCookie = null;
        return confirmation;
      }
      throw StateError('Pairing $state. Show a fresh QR code on the PC.');
    }
    throw StateError('Pairing timed out. Show a fresh QR code on the PC.');
  }

  Future<String> registerPhone({
    required String name,
    required String publicKey,
  }) async {
    final session = _session;
    if (session == null) throw StateError('Approve this phone first.');
    final response = await _post(
      '/api/v1/device/register',
      bearer: session,
      body: {'name': name, 'publicKey': publicKey},
    );
    pcName = computerName(response['pcName']);
    final id = response['id'];
    if (id is! String || !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(id)) {
      throw const FormatException('PC returned an invalid device identity.');
    }
    return id;
  }

  Future<void> authenticateDevice({
    required String id,
    required Future<String> Function(String nonce) signChallenge,
  }) async {
    final challenge = await _post('/api/v1/device/challenge', body: {'id': id});
    final nonce = challenge['nonce'];
    if (nonce is! String || nonce.isEmpty) {
      throw const FormatException('PC returned an invalid login challenge.');
    }
    final signature = await signChallenge(nonce);
    final response = await _post(
      '/api/v1/device/session',
      body: {'id': id, 'nonce': nonce, 'signature': signature},
    );
    final session = response['session'];
    if (session is! String || session.isEmpty) {
      throw const FormatException('PC did not issue a new session.');
    }
    pcName = computerName(response['pcName']);
    _session = session;
  }

  Future<Map<String, dynamic>> remoteIdentity() async {
    final session = _session;
    if (session == null || link.trustedCertificatePem == null) {
      throw StateError('A trusted LAN device session is required.');
    }
    return _post('/api/v1/device/remote-identity', bearer: session);
  }

  Future<void> connect() async {
    final session = _session;
    if (session == null) throw StateError('Approve this phone first.');
    onStatus('Opening secure control link…');
    final result = await _post('/api/v1/control-ticket', bearer: session);
    final ticket = result['ticket'];
    if (ticket is! String || ticket.isEmpty) {
      throw const FormatException('PC did not issue a control ticket.');
    }
    final address = link.origin
        .resolve('/ws/v1/control')
        .replace(scheme: 'wss');
    final socket = await WebSocket.connect(
      address.toString(),
      protocols: ['remotelink.v1', 'ticket.$ticket'],
      headers: {
        'Origin': link.origin.origin,
        HttpHeaders.cookieHeader: 'remotelink_session=$session',
      },
      customClient: _http,
    ).timeout(const Duration(seconds: 8));
    if (_closed) {
      unawaited(socket.close());
      throw StateError('Connection cancelled.');
    }
    _socket = socket;
    _transport = 'WebSocket';
    final ready = Completer<void>();
    void lost() {
      if (_closed || !_readyForInput) return;
      _readyForInput = false;
      _heartbeat?.cancel();
      onLinkEvent?.call(LinkEvent.lost);
    }

    socket.listen(
      (data) {
        if (_closed) return;
        try {
          final message = jsonDecode(data as String) as Map<String, dynamic>;
          switch (message['type']) {
            case 'ready':
              if (ready.isCompleted) return;
              _readyForInput = true;
              supportsRecenter = message['recenter'] == true;
              _supportsDrag = message['drag'] == true;
              _lastPong = DateTime.now();
              if (!ready.isCompleted) ready.complete();
              onStatus('Connected over secure WebSocket');
            case 'pong':
              _lastPong = DateTime.now();
              final pingTimer = _pingTimer;
              if (pingTimer != null) {
                _rttSamples.add(pingTimer.elapsedMicroseconds / 1000);
                if (_rttSamples.length > 120) _rttSamples.removeAt(0);
                _pingTimer = null;
              }
              if (message['received'] is num) {
                _serverReceived = (message['received'] as num).toInt();
              }
              if (message['movesReceived'] is num) {
                _serverMovesReceived = (message['movesReceived'] as num)
                    .toInt();
              }
              if (message['serverApplyMs'] is num) {
                _serverApplyMs = (message['serverApplyMs'] as num).toDouble();
              }
            case 'error':
              onStatus('PC input unavailable: ${message['code']}');
            case 'power-result':
              final id = message['requestId'];
              if (id is String && message['status'] is String) {
                _pendingPowerResults
                    .remove(id)
                    ?.complete(message['status'] == 'accepted');
              }
            case 'present-result':
              if (message['laser'] is bool) {
                _presentationLaser.value = message['laser'] as bool;
              }
              final presentId = message['requestId'];
              if (presentId is String && message['status'] == 'rejected') {
                _pendingPresentationResults
                    .remove(presentId)
                    ?.completeError(
                      StateError(
                        message['error'] is String
                            ? message['error'] as String
                            : 'PowerPoint could not perform that action.',
                      ),
                    );
              }
              if (presentId is String) {
                _pendingPresentationResults
                    .remove(presentId)
                    ?.complete(message['status'] == 'accepted');
              }
              if (message['status'] == 'rejected' &&
                  message['error'] is String) {
                onStatus(message['error'] as String);
              }
          }
        } on FormatException {
          onStatus('PC sent an invalid control message.');
        } on TypeError {
          onStatus('PC sent an invalid control message.');
        }
      },
      onError: (Object error) {
        lost();
        if (!ready.isCompleted) ready.completeError(error);
        onStatus('Control link failed: $error');
      },
      onDone: () {
        lost();
        if (!ready.isCompleted) {
          ready.completeError(StateError('PC closed the control link.'));
        }
        _heartbeat?.cancel();
        for (final result in _pendingPowerResults.values) {
          if (!result.isCompleted) result.complete(false);
        }
        _pendingPowerResults.clear();
        if (!_closed) _connectionInterruptions++;
        _transport = 'Disconnected';
        onStatus('Disconnected from PC');
      },
      cancelOnError: true,
    );
    await ready.future.timeout(const Duration(seconds: 8));
    if (!connected) throw const SocketException("Control link closed.");
    _heartbeat = Timer.periodic(const Duration(seconds: 2), (_) {
      final lastPong = _lastPong;
      if (lastPong == null ||
          DateTime.now().difference(lastPong) > const Duration(seconds: 12)) {
        lost();
        unawaited(socket.close());
        onStatus('Control link timed out. Reconnect from the PC.');
      } else {
        if (_pingTimer == null) {
          final timer = Stopwatch()..start();
          if (send('ping')) _pingTimer = timer;
        }
      }
    });
  }

  @override
  bool send(String type, [Map<String, Object?> fields = const {}]) {
    final socket = _socket;
    if (!connected || socket == null) return false;
    try {
      socket.add(jsonEncode({'v': 1, 'type': type, ...fields}));
      return true;
    } on StateError {
      return false;
    } on WebSocketException {
      return false;
    }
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
    if (x < 0 || x > 1000 || y < 0 || y > 1000) return;
    send('laser-position', {'x': x, 'y': y});
  }

  @override
  Future<bool> requestSleep() async {
    if (!connected) return false;
    final random = Random.secure();
    final requestId = List<int>.generate(
      16,
      (_) => random.nextInt(256),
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
  bool requestScreenShare() => false;

  @override
  bool stopScreenShare() => false;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _heartbeat?.cancel();
    _http.close(force: true);
    try {
      await _socket?.close().timeout(const Duration(seconds: 2));
    } catch (_) {
      // A dead network must not block a fresh signed session indefinitely.
    }
    for (final result in _pendingPowerResults.values) {
      if (!result.isCompleted) result.complete(false);
    }
    _pendingPowerResults.clear();
    for (final result in _pendingPresentationResults.values) {
      if (!result.isCompleted) result.complete(false);
    }
    _pendingPresentationResults.clear();
    _http.close(force: true);
    _screenShareActive.dispose();
    _screenStatus.dispose();
    _presentationLaser.dispose();
    _session = null;
    _pendingCookie = null;
    _transport = 'Disconnected';
  }
}
