import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/lan_client.dart';

class AirMousePage extends StatefulWidget {
  const AirMousePage({required this.client, super.key});
  final RemoteLinkInputClient client;

  @override
  State<AirMousePage> createState() => _AirMousePageState();
}

class _AirMousePageState extends State<AirMousePage> {
  static const _methods = MethodChannel('remotelink/air');
  static const _events = EventChannel('remotelink/air/events');
  StreamSubscription<dynamic>? _subscription;
  Timer? _connectionWatch;
  bool _active = false;
  bool _starting = false;
  String _message = 'Hold the phone comfortably and turn it to move the cursor.';

  @override
  void initState() {
    super.initState();
    _connectionWatch = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_active && !widget.client.connected) {
        unawaited(_stop());
        setState(() => _message = 'Connection lost. Reconnect to your PC first.');
      }
    });
    _subscription = _events.receiveBroadcastStream().listen(_onEvent,
      onError: (Object _) {
        if (mounted) setState(() => _message = 'Air Mouse sensor service is unavailable.');
      });
  }

  void _onEvent(dynamic event) {
    if (!mounted || event is! Map) return;
    final value = event['value'];
    switch (event['type']) {
      case 'status':
        setState(() {
          _active = value == 'running';
          _starting = false;
          _message = _active
              ? 'Air Mouse is active. Volume up clicks left, volume down clicks right.'
              : 'Air Mouse stopped. You can start it again.';
        });
      case 'move':
      case 'click':
        if (!_active) return;
        if (!widget.client.connected) {
          unawaited(_stop());
          return;
        }
        if (event['type'] == 'move' && value is Map &&
            value['dx'] is int && value['dy'] is int) {
          widget.client.send('move', {'dx': value['dx'], 'dy': value['dy']});
        } else if (event['type'] == 'click' && (value == 'left' || value == 'right')) {
          widget.client.send('click', {'button': value});
        }
    }
  }

  Future<void> _start() async {
    if (_starting || _active || !widget.client.connected) {
      return;
    }
    setState(() => _starting = true);
    try {
      final ok = await _methods.invokeMethod<bool>('start') ?? false;
      if (!ok && mounted) {
        setState(() {
          _starting = false;
          _message = 'A gyroscope or foreground service is unavailable on this phone.';
        });
      }
    } on PlatformException {
      if (mounted) setState(() { _starting = false; _message = 'Could not start Air Mouse.'; });
    }
  }

  Future<void> _stop() async {
    if (mounted) setState(() { _active = false; _starting = false; });
    try { await _methods.invokeMethod<void>('stop'); } on PlatformException { /* Service already stopped. */ }
  }

  @override
  void dispose() {
    _connectionWatch?.cancel();
    unawaited(_subscription?.cancel());
    unawaited(_methods.invokeMethod<void>('stop').catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Air Mouse')),
    body: ListView(padding: const EdgeInsets.all(24), children: [
      const Icon(Icons.screen_rotation, size: 56),
      const SizedBox(height: 16),
      Text(_message, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _starting ? null : _active ? _stop : _start,
        child: Text(_active ? 'Stop Air Mouse' : _starting ? 'Starting…' : 'Start Air Mouse'),
      ),
      const SizedBox(height: 16),
      const Text('You can turn the screen off after starting. Use the notification or return here to stop. '
          'Volume buttons may be reserved by other apps or your phone.'),
    ]),
  );
}
