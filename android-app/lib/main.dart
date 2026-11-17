import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'core/lan_client.dart';
import 'core/pairing_link.dart';

void main() => runApp(const RemoteLinkApp());

class RemoteLinkApp extends StatelessWidget {
  const RemoteLinkApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'RemoteLink',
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
  RemoteLinkLanClient? _client;
  String _status = 'Scan the temporary pairing QR shown on your PC.';
  bool _connected = false;
  bool _busy = false;
  bool _manual = false;
  double _sensitivity = 1;

  @override
  void dispose() {
    _linkInput.dispose();
    _textInput.dispose();
    final client = _client;
    if (client != null) unawaited(client.close());
    super.dispose();
  }

  Future<void> _scan() async {
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const ScanPage()),
    );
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
    final client = RemoteLinkLanClient(link, onStatus: (message) {
      if (mounted) setState(() => _status = message);
    });
    _client = client;
    try {
      await client.pair();
      await client.connect();
      if (mounted) setState(() => _connected = true);
    } catch (error) {
      await client.close();
      if (mounted) {
        setState(() {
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

  Future<void> _disconnect() async {
    final client = _client;
    _client = null;
    if (client != null) await client.close();
    if (mounted) {
      setState(() {
        _connected = false;
        _status = 'Disconnected. Scan a fresh pairing QR to reconnect.';
      });
    }
  }

  void _send(String type, Map<String, Object?> fields) {
    if (_client?.send(type, fields) != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Input was not sent. Check the connection.')),
      );
    }
  }

  void _sendText() {
    final value = _textInput.text;
    if (value.isEmpty) return;
    if (value.length > 256 || value.runes.any((r) => r < 32 || r == 127)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Use up to 256 characters without line breaks.')),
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
                  const Spacer(),
                  const Icon(Icons.mouse_outlined, size: 72),
                  const SizedBox(height: 16),
                  const Text('Your phone. Your PC.', textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _busy ? null : _scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan PC pairing QR'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => setState(() => _manual = !_manual),
                    child: Text(_manual ? 'Hide link entry' : 'Enter link manually'),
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
                      onPressed: _busy ? null : () => unawaited(_pair(_linkInput.text)),
                      child: const Text('Connect'),
                    ),
                  ],
                  const Spacer(),
                  const Text('First pairing requires approval on your awake PC.',
                      textAlign: TextAlign.center),
                ] else ...[
                  Expanded(
                    child: Touchpad(
                      client: _client!,
                      sensitivity: _sensitivity,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(children: [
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
                  ]),
                  Row(children: [
                    const Text('Sensitivity'),
                    Expanded(
                      child: Slider(
                        value: _sensitivity,
                        min: 0.5,
                        max: 2.5,
                        onChanged: (value) => setState(() => _sensitivity = value),
                      ),
                    ),
                  ]),
                  ExpansionTile(
                    title: const Text('Keyboard'),
                    children: [
                      Row(children: [
                        Expanded(
                          child: TextField(
                            controller: _textInput,
                            decoration: const InputDecoration(hintText: 'Text to send'),
                            onSubmitted: (_) => _sendText(),
                          ),
                        ),
                        IconButton(onPressed: _sendText, icon: const Icon(Icons.send)),
                      ]),
                      Wrap(spacing: 8, children: [
                        for (final key in ['Escape', 'Tab', 'Backspace', 'Enter'])
                          TextButton(
                            onPressed: () => _send('key', {'key': key}),
                            child: Text(key),
                          ),
                      ]),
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
        body: MobileScanner(onDetect: (capture) {
          if (_handled) return;
          for (final barcode in capture.barcodes) {
            if (barcode.rawValue case final String value) {
              _handled = true;
              Navigator.of(context).pop(value);
              return;
            }
          }
        }),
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
        DateTime.now().difference(_downAt!) < const Duration(milliseconds: 350)) {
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
          child: const Text('Touchpad\n\nMove • Tap to click • Two fingers to scroll',
              textAlign: TextAlign.center),
        ),
      );
}
