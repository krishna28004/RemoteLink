import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/lan_client.dart';

class AirMousePage extends StatefulWidget {
  const AirMousePage({required this.client, this.ended, super.key});
  final Listenable? ended;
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
  double _sensitivity = 1;
  String _message = 'Tilt your phone to move the pointer.';

  @override
  void initState() {
    super.initState();
    widget.ended?.addListener(_retire);
    unawaited(_loadSensitivity());
    _connectionWatch = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_active && !widget.client.connected) {
        unawaited(_stop());
        setState(
          () => _message = 'Connection lost. Reconnect to your PC first.',
        );
      }
    });
    _subscription = _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object _) {
        if (mounted) {
          setState(() => _message = 'Air Mouse sensor service is unavailable.');
        }
      },
    );
  }

  Future<void> _loadSensitivity() async {
    try {
      final value = await _methods.invokeMethod<double>('getSensitivity');
      if (mounted && value != null && value.isFinite) {
        setState(() => _sensitivity = value.clamp(.6, 1.8).toDouble());
      }
    } on PlatformException {
      // Keep the default if the service is unavailable.
    } on MissingPluginException {
      // The page can also be opened in a platform preview.
    }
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
              ? 'Air Mouse is active. You can turn the screen off.'
              : value == 'unavailable'
              ? 'Air Mouse could not start. Check the phone’s sensor and permissions.'
              : 'Tilt your phone to move the pointer.';
        });
      case 'move':
      case 'scroll':
      case 'click':
        if (!_active) return;
        if (!widget.client.connected) {
          unawaited(_stop());
          return;
        }
        if (event['type'] == 'move' &&
            value is Map &&
            value['dx'] is int &&
            value['dy'] is int) {
          widget.client.send('move', {'dx': value['dx'], 'dy': value['dy']});
        } else if (event['type'] == 'scroll' && (value == 1 || value == -1)) {
          widget.client.send('scroll', {'x': 0, 'y': value});
        } else if (event['type'] == 'click' &&
            (value == 'left' || value == 'right')) {
          widget.client.send('click', {'button': value});
        }
    }
  }

  Future<void> _saveSensitivity(double value) async {
    try {
      await _methods.invokeMethod<bool>('setSensitivity', value);
    } on PlatformException {
      if (mounted) setState(() => _message = 'Could not save sensitivity.');
    } on MissingPluginException {
      if (mounted) setState(() => _message = 'Sensitivity is unavailable.');
    }
  }

  Future<void> _buttonSettings() async {
    final enabled = await _methods.invokeMethod<bool>('buttonsEnabled') == true;
    if (!mounted) return;
    final accept = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          enabled ? 'Screen-off buttons enabled' : 'Screen-off buttons',
        ),
        content: const Text(
          'Android Accessibility can send hardware key events to RemoteLink while Air Mouse is active. Only the volume keys are used. Taps send PC clicks and holds send scrolling. Other keys pass through. No key history or screen content is read or saved by this service. Some phones reserve buttons while locked.\n\nIn Accessibility, select RemoteLink Air Mouse buttons.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(enabled ? 'Manage' : 'Agree and open settings'),
          ),
        ],
      ),
    );
    if (accept == true && mounted) {
      await _methods.invokeMethod<bool>('buttonSettings');
    }
  }

  void _recenter() {
    final client = widget.client;
    String? error;
    if (!client.connected) {
      error = 'Reconnect to your PC first.';
    } else if (client is! RecenterCapability ||
        !(client as RecenterCapability).supportsRecenter) {
      error = 'Update RemoteLink on Windows to use Recenter.';
    } else if (!client.send('recenter')) {
      error = 'Could not send Recenter. Try again.';
    }
    if (error != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _start() async {
    if (!widget.client.connected) {
      setState(() => _message = 'Reconnect to your PC first.');
      return;
    }
    if (_starting || _active) {
      return;
    }
    setState(() => _starting = true);
    try {
      final ok = await _methods.invokeMethod<bool>('start') ?? false;
      if (!ok && mounted) {
        setState(() {
          _starting = false;
          _message =
              'A gyroscope or foreground service is unavailable on this phone.';
        });
      }
    } on PlatformException {
      if (mounted) {
        setState(() {
          _starting = false;
          _message = 'Could not start Air Mouse.';
        });
      }
    }
  }

  Future<void> _stop() async {
    if (mounted) {
      setState(() {
        _active = false;
        _starting = false;
      });
    }
    try {
      await _methods.invokeMethod<void>('stop');
    } on PlatformException {
      /* Service already stopped. */
    }
  }

  void _retire() {
    _connectionWatch?.cancel();
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_methods.invokeMethod<void>('stop').catchError((Object _) {}));
  }

  @override
  void dispose() {
    widget.ended?.removeListener(_retire);
    if (_subscription != null) _retire();
    super.dispose();
  }

  static const _ink = Color(0xff141414);
  static const _paper = Color(0xfff5edde);
  static const _gold = Color(0xffefc477);

  Widget _hint(String key, String action) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xffa29e95)),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(key, style: const TextStyle(fontSize: 13, color: _paper)),
      ),
      const SizedBox(width: 8),
      Text(action, style: const TextStyle(fontSize: 14, color: _paper)),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _ink,
    appBar: AppBar(
      backgroundColor: _ink,
      foregroundColor: _paper,
      surfaceTintColor: _ink,
      title: const Text('Air Mouse'),
      centerTitle: false,
      actions: [
        IconButton(
          tooltip: 'Screen-off buttons',
          onPressed: _buttonSettings,
          icon: const Icon(Icons.volume_up_outlined),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: LayoutBuilder(
            builder: (context, box) {
              final heroHeight = (box.maxHeight - 350).clamp(
                130.0,
                box.maxWidth * .72 + 130,
              );
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          children: [
                            Image.asset(
                              'assets/air_mouse.png',
                              height: heroHeight,
                              width: double.infinity,
                              fit: BoxFit.contain,
                              excludeFromSemantics: true,
                              color: _ink,
                              colorBlendMode: BlendMode.screen,
                            ),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                _message,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 16,
                                  color: _paper,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  const Expanded(
                                    child: Text(
                                      'Sensitivity',
                                      style: TextStyle(
                                        color: _paper,
                                        fontSize: 17,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${_sensitivity.toStringAsFixed(1)}×',
                                    style: const TextStyle(
                                      color: _paper,
                                      fontSize: 16,
                                    ),
                                  ),
                                ],
                              ),
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 2,
                                  activeTrackColor: _gold,
                                  inactiveTrackColor: const Color(0xff625f5a),
                                  thumbColor: _paper,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 6,
                                  ),
                                ),
                                child: Slider(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 19,
                                    horizontal: 6,
                                  ),
                                  value: _sensitivity,
                                  min: .6,
                                  max: 1.8,
                                  divisions: 12,
                                  label: '${_sensitivity.toStringAsFixed(1)}×',
                                  onChanged: (value) =>
                                      setState(() => _sensitivity = value),
                                  onChangeEnd: (value) =>
                                      unawaited(_saveSensitivity(value)),
                                ),
                              ),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                onTap: _recenter,
                                leading: const Icon(Icons.gps_fixed),
                                title: const Text('Recenter'),
                                trailing: const Icon(Icons.center_focus_strong),
                              ),
                              const Center(
                                child: Text(
                                  'Hold + / − to scroll up / down',
                                  style: TextStyle(color: _paper),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 24,
                                runSpacing: 10,
                                children: [
                                  _hint('Vol +', 'Left click'),
                                  _hint('Vol −', 'Right click'),
                                ],
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: _active ? _gold : _paper,
                              foregroundColor: _ink,
                              minimumSize: const Size(0, 54),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: _starting
                                ? null
                                : _active
                                ? _stop
                                : _start,
                            icon: Icon(_active ? Icons.stop : Icons.play_arrow),
                            label: Text(
                              _active
                                  ? 'Stop Air Mouse'
                                  : _starting
                                  ? 'Starting…'
                                  : 'Start Air Mouse',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}
