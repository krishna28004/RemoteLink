import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'pairing_link.dart';

class RemoteLinkLanClient {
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

  final PairingLink link;
  void Function(String) onStatus;
  late final HttpClient _http;
  WebSocket? _socket;
  Timer? _heartbeat;
  String? _pendingCookie;
  String? _session;
  DateTime? _lastPong;
  bool _closed = false;

  bool get connected => _socket?.readyState == WebSocket.open;

  Future<Map<String, dynamic>> _post(
    String path, {
    Map<String, Object?>? body,
    String? cookie,
    String? bearer,
  }) async {
    if (_closed) throw StateError('Connection closed.');
    final request = await _http.postUrl(link.origin.resolve(path));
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
    final response = await request.close();
    final text = await utf8.decoder.bind(response).join();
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
      throw HttpException(
        '$path returned ${response.statusCode}. '
        '${response.statusCode == 401 ? 'Pairing expired or device revoked.' : 'Check the PC connection details.'}',
      );
    }
    try {
      return jsonDecode(text) as Map<String, dynamic>;
    } on FormatException {
      throw const FormatException('PC returned an invalid response.');
    }
  }

  Future<String> pair() async {
    onStatus('Requesting approval from your PC…');
    final pending = await _post(
      '/api/v1/pair',
      body: {'invitation': link.invitation},
    );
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
    _session = session;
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
    _socket = socket;
    final ready = Completer<void>();
    socket.listen(
      (data) {
        try {
          final message = jsonDecode(data as String) as Map<String, dynamic>;
          switch (message['type']) {
            case 'ready':
              _lastPong = DateTime.now();
              if (!ready.isCompleted) ready.complete();
              onStatus('Connected over secure WebSocket');
            case 'pong':
              _lastPong = DateTime.now();
            case 'error':
              onStatus('PC input unavailable: ${message['code']}');
          }
        } on FormatException {
          onStatus('PC sent an invalid control message.');
        } on TypeError {
          onStatus('PC sent an invalid control message.');
        }
      },
      onError: (Object error) {
        if (!ready.isCompleted) ready.completeError(error);
        onStatus('Control link failed: $error');
      },
      onDone: () {
        if (!ready.isCompleted) {
          ready.completeError(StateError('PC closed the control link.'));
        }
        _heartbeat?.cancel();
        onStatus('Disconnected from PC');
      },
      cancelOnError: true,
    );
    await ready.future.timeout(const Duration(seconds: 8));
    _heartbeat = Timer.periodic(const Duration(seconds: 2), (_) {
      final lastPong = _lastPong;
      if (lastPong == null ||
          DateTime.now().difference(lastPong) > const Duration(seconds: 12)) {
        unawaited(socket.close());
        onStatus('Control link timed out. Reconnect from the PC.');
      } else {
        send('ping');
      }
    });
  }

  bool send(String type, [Map<String, Object?> fields = const {}]) {
    final socket = _socket;
    if (_closed || socket?.readyState != WebSocket.open) return false;
    socket!.add(jsonEncode({'v': 1, 'type': type, ...fields}));
    return true;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _heartbeat?.cancel();
    await _socket?.close();
    _http.close(force: true);
    _session = null;
    _pendingCookie = null;
  }
}
