import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class BluetoothButton extends StatelessWidget {
  const BluetoothButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Bluetooth mouse',
    icon: const Icon(Icons.bluetooth),
    onPressed: () =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const _MousePage())),
  );
}

class _MousePage extends StatefulWidget {
  const _MousePage();

  @override
  State<_MousePage> createState() => _MousePageState();
}

class _MousePageState extends State<_MousePage> with WidgetsBindingObserver {
  static const _channel = MethodChannel('remotelink/mouse');
  List<String> _computers = [];
  String? _connected, _error;
  bool _busy = false;
  int _epoch = 0;
  double _dx = 0, _dy = 0, _wheel = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      if (mounted && call.method == 'disconnected' && _connected != null) {
        _fail('disconnected');
      }
    });
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _epoch++;
      _connected = null;
      _busy = false;
      _computers = [];
      unawaited(_stop());
    } else if (state == AppLifecycleState.resumed &&
        !_busy &&
        _connected == null &&
        _error != 'permission') {
      _load();
    }
  }

  @override
  void dispose() {
    _epoch++;
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    unawaited(_stop());
    super.dispose();
  }

  Future<void> _stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Android versions before API 28 have no HID Device profile.
    } on PlatformException {
      // Android also releases the profile on activity stop.
    }
  }

  void _fail(String code) {
    _epoch++;
    setState(() {
      _error = code;
      _computers = [];
      _connected = null;
      _busy = false;
    });
    unawaited(_stop());
  }

  Future<void> _load([int? index]) async {
    if (_busy) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (index == null) {
        final pcs = await _channel.invokeListMethod<String>('list');
        if (epoch == _epoch) _computers = pcs ?? [];
      } else {
        await _channel.invokeMethod<void>('connect', index);
        if (epoch == _epoch) {
          _connected = _computers[index];
          _dx = _dy = _wheel = 0;
        }
      }
      if (epoch == _epoch) setState(() => _busy = false);
    } on MissingPluginException {
      if (epoch == _epoch) _fail('unsupported');
    } on PlatformException catch (e) {
      if (epoch == _epoch) _fail(e.code);
    }
  }

  Future<void> _pair() async {
    final epoch = ++_epoch;
    setState(() => _busy = true);
    try {
      await _channel.invokeMethod<void>('pair');
      if (epoch == _epoch) {
        setState(() {
          _busy = false;
          _error = 'pairing';
        });
      }
    } on PlatformException catch (e) {
      if (epoch == _epoch) _fail(e.code);
    }
  }

  Future<void> _settings() async {
    try {
      await _channel.invokeMethod<void>('settings');
    } on PlatformException {
      if (mounted) _fail('unavailable');
    }
  }

  Future<void> _report(int button, int x, int y, int wheel) async {
    if (_connected == null || !mounted) return;
    final epoch = _epoch;
    try {
      await _channel.invokeMethod<void>(
        'report',
        Uint8List.fromList([button, x, y, wheel]),
      );
    } on PlatformException {
      if (epoch == _epoch) _fail('disconnected');
    }
  }

  void _click(int button) {
    unawaited(_report(button, 0, 0, 0));
    unawaited(_report(0, 0, 0, 0));
  }

  void _move(ScaleUpdateDetails event) {
    if (event.pointerCount == 1) {
      _dx += event.focalPointDelta.dx * 1.5;
      _dy += event.focalPointDelta.dy * 1.5;
    } else if (event.pointerCount == 2) {
      _wheel -= event.focalPointDelta.dy / 24;
    }
    final x = _dx.truncate().clamp(-127, 127).toInt();
    final y = _dy.truncate().clamp(-127, 127).toInt();
    final w = _wheel.truncate().clamp(-8, 8).toInt();
    if (x == 0 && y == 0 && w == 0) return;
    _dx -= x;
    _dy -= y;
    _wheel -= w;
    unawaited(_report(0, x, y, w));
  }

  String get _message => switch (_error) {
    'permission' =>
      'Allow Nearby devices in RemoteLink permissions to see paired PCs.',
    'disabled' => 'Turn on Bluetooth to find paired PCs.',
    'unsupported' => 'Bluetooth mouse mode needs Android 9 or newer and phone support for Bluetooth HID Device.',
    'timeout' =>
      'The PC did not respond. Wake it and check Bluetooth on both devices.',
    'disconnected' => 'Mouse disconnected. Check the PC and refresh the list.',
    'pairing' => 'Keep this screen open. On Windows choose Add device → Bluetooth, select your phone and confirm the code. Refresh below and tap your PC.',
    'host-refused' => 'Mouse connection refused. Choose Pair as mouse and check Bluetooth on Windows.',
    null => 'Tap a paired PC. For first use, choose Pair as mouse and allow your phone to be visible. On Windows choose Add device → Bluetooth.',
    _ => 'Could not start Bluetooth mouse mode. Check pairing and close other Bluetooth mouse apps.',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Bluetooth mouse')),
    body: SafeArea(
      minimum: const EdgeInsets.all(16),
      child: _connected == null
          ? ListView(
              children: [
                if (_busy) ...[
                  const LinearProgressIndicator(),
                  const SizedBox(height: 12),
                  Text(
                    _computers.isEmpty
                        ? 'Checking paired devices…'
                        : 'Connecting to PC…',
                  ),
                ] else ...[
                  if (_computers.isNotEmpty) ...[
                    Text(
                      'Paired PCs',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    for (var i = 0; i < _computers.length; i++)
                      ListTile(
                        leading: const Icon(Icons.computer),
                        title: Text(_computers[i]),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _load(i),
                      ),
                    const Divider(),
                  ],
                  Text(_message),
                  const SizedBox(height: 16),
                  if (_error != 'unsupported') ...[
                    if (_error != 'disabled')
                      FilledButton(
                        onPressed: _pair,
                        child: const Text('Pair as mouse'),
                      ),
                    FilledButton(
                      onPressed: _settings,
                      child: const Text('Bluetooth settings'),
                    ),
                    TextButton(
                      onPressed: () => _load(),
                      child: const Text('Refresh paired PCs'),
                    ),
                  ],
                ],
              ],
            )
          : Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.bluetooth_connected),
                  title: Text(
                    _connected!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: const Text('Connected · Back to disconnect'),
                ),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _click(1),
                    onScaleUpdate: _move,
                    child: Card(
                      child: const Center(
                        child: Text(
                          'Slide to move · Tap to click\nScroll with two fingers',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () => _click(1),
                        child: const Text('Left click'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _click(2),
                        child: const Text('Right click'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    ),
  );
}
