import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'core/device_identity.dart';
import 'core/lan_client.dart';
import 'core/pairing_link.dart';
import 'core/trusted_pc_store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RemoteLinkApp());
}

class RemoteLinkApp extends StatelessWidget {
  const RemoteLinkApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'RemoteLink',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF80D6B4),
        brightness: Brightness.dark,
      ),
    ),
    home: const RemoteLinkHome(),
  );
}

class RemoteLinkHome extends StatefulWidget {
  const RemoteLinkHome({super.key});

  @override
  State<RemoteLinkHome> createState() => _RemoteLinkHomeState();
}

class _RemoteLinkHomeState extends State<RemoteLinkHome> {
  final _linkInput = TextEditingController();
  final _textInput = TextEditingController();
  final _trustedPcStore = TrustedPcStore();
  RemoteLinkLanClient? _client;
  List<TrustedPc> _trustedPcs = [];
  String _status = 'Scan the temporary pairing QR shown on your PC.';
  bool _connected = false;
  bool _busy = false;
  bool _manual = false;
  bool _loadingDevices = true;
  double _sensitivity = 1;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTrustedPcs());
  }

  Future<void> _loadTrustedPcs() async {
    try {
      final devices = await _trustedPcStore.load();
      if (mounted) {
        setState(() {
          _trustedPcs = devices;
          _loadingDevices = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingDevices = false;
          _status = 'Could not open the phone’s secure device storage.';
        });
      }
    }
  }

  @override
  void dispose() {
    _linkInput.dispose();
    _textInput.dispose();
    final client = _client;
    if (client != null) unawaited(client.close());
    super.dispose();
  }

  Future<void> _scan() async {
    final value = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const ScanPage()));
    if (value != null && mounted) unawaited(_pair(value));
  }

  Future<void> _pair(String value) async {
    if (_busy) return;
    PairingLink link;
    try {
      link = PairingLink.parse(value);
    } on FormatException catch (error) {
      setState(() => _status = error.message);
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Connecting to ${link.origin.host}…';
    });
    final client = RemoteLinkLanClient(
      link,
      onStatus: (message) {
        if (mounted) setState(() => _status = message);
      },
    );
    _client = client;
    try {
      await client.pair();
      var remembered = false;
      try {
        final identity = PhoneDeviceIdentity.create();
        final deviceId = await client.registerPhone(
          name: 'RemoteLink phone',
          publicKey: identity.publicKey,
        );
        final certificatePem = link.trustedCertificatePem;
        final record = TrustedPc(
          id: deviceId,
          name: link.origin.host,
          origin: link.origin.toString(),
          certificatePem: certificatePem == null
              ? null
              : utf8.decode(certificatePem),
          privateScalarHex: identity.privateScalarHex,
        );
        final devices = [..._trustedPcs.where((d) => d.id != deviceId), record];
        await _trustedPcStore.save(devices);
        if (mounted) setState(() => _trustedPcs = devices);
        remembered = true;
      } catch (error) {
        if (mounted) {
          setState(
            () => _status =
                'Pairing approved, but this PC could not be saved securely: $error',
          );
        }
      }
      await client.connect();
      if (mounted) {
        setState(() {
          _connected = true;
          _status = remembered
              ? 'Connected to ${link.origin.host}.'
              : 'Connected for this session. Pair this phone again to save it.';
        });
      }
    } catch (error) {
      await client.close();
      if (mounted) {
        setState(() {
          _client = null;
          _status = error.toString().contains('CERTIFICATE_VERIFY_FAILED')
              ? (link.trustedCertificatePem != null
                    ? 'The PC certificate did not match this QR. Restart the latest RemoteLink tray on Windows and scan a fresh pairing QR.'
                    : 'Secure certificate validation failed. Check the PC address and scan a fresh pairing QR.')
              : 'Connection failed: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectTrusted(TrustedPc device) async {
    if (_busy || _connected) return;
    final origin = Uri.tryParse(device.origin);
    if (origin == null || origin.scheme != 'https') {
      setState(
        () =>
            _status = 'Saved PC details are invalid. Forget it and pair again.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Signing in to ${device.name}…';
    });
    final link = PairingLink.trusted(
      origin: origin,
      trustedCertificatePem: device.certificatePem == null
          ? null
          : utf8.encode(device.certificatePem!),
    );
    final client = RemoteLinkLanClient(
      link,
      onStatus: (message) {
        if (mounted) setState(() => _status = message);
      },
    );
    _client = client;
    try {
      await client.authenticateDevice(
        id: device.id,
        signChallenge: (nonce) => PhoneDeviceIdentity.signChallenge(
          device.privateScalarHex,
          '${device.id}:$nonce',
        ),
      );
      await client.connect();
      if (mounted) {
        setState(() {
          _connected = true;
          _status = 'Connected to ${device.name}.';
        });
      }
    } catch (error) {
      await client.close();
      final errorText = error.toString();
      final revoked = errorText.contains('401');
      if (revoked) {
        await _trustedPcStore.forget(device.id);
      }
      if (mounted) {
        setState(() {
          _client = null;
          if (revoked) {
            _trustedPcs = _trustedPcs.where((d) => d.id != device.id).toList();
          }
          _status = revoked
              ? 'This phone is no longer approved on ${device.name}. Approve it again from Windows.'
              : errorText.contains('423')
              ? '${device.name} is paused. Resume RemoteLink on Windows and try again.'
              : 'Could not connect to ${device.name}: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget(TrustedPc device) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forget this PC?'),
        content: Text(
          'Remove ${device.name} and its saved phone credential from this Android app? Access approval on Windows must be revoked separately from the RemoteLink tray.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _trustedPcStore.forget(device.id);
    if (mounted) {
      setState(() {
        _trustedPcs = _trustedPcs.where((d) => d.id != device.id).toList();
        _status = 'Removed from this phone. Revoke phone access on Windows to block it there.';
      });
    }
  }

  Future<void> _disconnect() async {
    final client = _client;
    _client = null;
    if (client != null) await client.close();
    if (mounted) {
      setState(() {
        _connected = false;
        _status = _trustedPcs.isEmpty
            ? 'Disconnected. Scan a fresh pairing QR to reconnect.'
            : 'Disconnected. Select a saved PC to reconnect.';
      });
    }
  }

  void _send(String type, Map<String, Object?> fields) {
    if (_client?.send(type, fields) != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Input was not sent. Check the connection.'),
        ),
      );
    }
  }

  void _sendText() {
    final value = _textInput.text;
    if (value.isEmpty) return;
    if (value.length > 256 || value.runes.any((r) => r < 32 || r == 127)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Use up to 256 characters without line breaks.'),
        ),
      );
      return;
    }
    if (_client?.send('text', {'text': value}) == true) _textInput.clear();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('RemoteLink')),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_status, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            if (!_connected) ...[
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_loadingDevices)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      if (_trustedPcs.isNotEmpty) ...[
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'My PCs',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ..._trustedPcs.map(
                          (device) => Card(
                            child: ListTile(
                              leading: const Icon(Icons.computer),
                              title: Text(device.name),
                              subtitle: Text(device.origin),
                              onTap: _busy
                                  ? null
                                  : () => unawaited(_connectTrusted(device)),
                              trailing: IconButton(
                                tooltip: 'Forget this PC',
                                onPressed: _busy
                                    ? null
                                    : () => unawaited(_forget(device)),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      const SizedBox(height: 16),
                      const Icon(Icons.mouse_outlined, size: 72),
                      const SizedBox(height: 16),
                      const Text(
                        'Your phone. Your PC.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: _busy ? null : _scan,
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('Scan PC pairing QR'),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _manual = !_manual),
                        child: Text(
                          _manual ? 'Hide link entry' : 'Enter link manually',
                        ),
                      ),
                      if (_manual) ...[
                        TextField(
                          controller: _linkInput,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'Full pairing link',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => unawaited(_pair(_linkInput.text)),
                          child: const Text('Connect'),
                        ),
                      ],
                      const SizedBox(height: 16),
                      const Text(
                        'First pairing requires approval on your awake PC.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              Expanded(
                child: Touchpad(client: _client!, sensitivity: _sensitivity),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _send('click', {'button': 'left'}),
                      child: const Text('Left click'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _send('click', {'button': 'right'}),
                      child: const Text('Right click'),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  const Text('Sensitivity'),
                  Expanded(
                    child: Slider(
                      value: _sensitivity,
                      min: 0.5,
                      max: 2.5,
                      onChanged: (value) =>
                          setState(() => _sensitivity = value),
                    ),
                  ),
                ],
              ),
              ExpansionTile(
                title: const Text('Keyboard'),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _textInput,
                          decoration: const InputDecoration(
                            hintText: 'Text to send',
                          ),
                          onSubmitted: (_) => _sendText(),
                        ),
                      ),
                      IconButton(
                        onPressed: _sendText,
                        icon: const Icon(Icons.send),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final key in [
                        'Enter',
                        'Backspace',
                        'Escape',
                        'Tab',
                        'Delete',
                        'ArrowLeft',
                        'ArrowRight',
                        'ArrowUp',
                        'ArrowDown',
                        'Home',
                        'End',
                        'PageUp',
                        'PageDown',
                        for (var number = 1; number <= 12; number++) 'F$number',
                      ])
                        TextButton(
                          onPressed: () => _send('key', {'key': key}),
                          child: Text(key),
                        ),
                    ],
                  ),
                ],
              ),
              TextButton.icon(
                onPressed: () => unawaited(_disconnect()),
                icon: const Icon(Icons.power_settings_new),
                label: const Text('Disconnect'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan pairing QR')),
    body: MobileScanner(
      onDetect: (capture) {
        if (_handled) return;
        for (final barcode in capture.barcodes) {
          if (barcode.rawValue case final String value) {
            _handled = true;
            Navigator.of(context).pop(value);
            return;
          }
        }
      },
    ),
  );
}

class Touchpad extends StatefulWidget {
  const Touchpad({required this.client, required this.sensitivity, super.key});

  final RemoteLinkLanClient client;
  final double sensitivity;

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> {
  final Map<int, Offset> _pointers = {};
  Timer? _frame;
  DateTime? _downAt;
  Offset? _downPosition;
  bool _tapCandidate = false;
  double _moveX = 0, _moveY = 0, _wheelX = 0, _wheelY = 0;

  @override
  void initState() {
    super.initState();
    _frame = Timer.periodic(const Duration(milliseconds: 16), (_) => _flush());
  }

  @override
  void dispose() {
    _frame?.cancel();
    super.dispose();
  }

  void _flush() {
    if (!widget.client.connected) {
      _moveX = _moveY = _wheelX = _wheelY = 0;
      return;
    }
    final dx = _moveX.truncate().clamp(-512, 512);
    final dy = _moveY.truncate().clamp(-512, 512);
    if (dx != 0 || dy != 0) {
      if (widget.client.send('move', {'dx': dx, 'dy': dy})) {
        _moveX -= dx;
        _moveY -= dy;
      } else {
        _moveX = _moveY = 0;
      }
    }
    final x = (_wheelX / 24).truncate().clamp(-16, 16);
    final y = (_wheelY / 24).truncate().clamp(-16, 16);
    if (x != 0 || y != 0) {
      if (widget.client.send('scroll', {'x': x, 'y': y})) {
        _wheelX -= x * 24;
        _wheelY -= y * 24;
      } else {
        _wheelX = _wheelY = 0;
      }
    }
  }

  void _down(PointerDownEvent event) {
    if (_pointers.isEmpty) {
      _tapCandidate = true;
      _downAt = DateTime.now();
      _downPosition = event.localPosition;
    } else {
      _tapCandidate = false;
      _moveX = _moveY = 0;
    }
    _pointers[event.pointer] = event.localPosition;
  }

  void _move(PointerMoveEvent event) {
    final previous = _pointers[event.pointer];
    if (previous == null) return;
    final delta = event.localPosition - previous;
    _pointers[event.pointer] = event.localPosition;
    if (_downPosition != null &&
        (event.localPosition - _downPosition!).distance > 8) {
      _tapCandidate = false;
    }
    if (_pointers.length == 2) {
      _wheelX -= delta.dx / 2;
      _wheelY += delta.dy / 2;
    } else if (!_tapCandidate) {
      _moveX += delta.dx * widget.sensitivity;
      _moveY += delta.dy * widget.sensitivity;
    }
  }

  void _up(PointerUpEvent event) {
    _flush();
    _pointers.remove(event.pointer);
    if (_tapCandidate &&
        _downAt != null &&
        DateTime.now().difference(_downAt!) <
            const Duration(milliseconds: 350)) {
      widget.client.send('click', {'button': 'left'});
    }
    _tapCandidate = false;
  }

  void _cancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    _tapCandidate = false;
    _moveX = _moveY = _wheelX = _wheelY = 0;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _cancel,
    child: Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Theme.of(context).colorScheme.outline),
      ),
      child: const Text(
        'Touchpad\n\nMove • Tap to click • Two fingers to scroll',
        textAlign: TextAlign.center,
      ),
    ),
  );
}
