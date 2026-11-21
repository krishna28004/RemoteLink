import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class PresentationPage extends StatefulWidget {
  const PresentationPage({
    required this.pcName,
    required this.sendAction,
    this.sendLaserPosition,
    super.key,
  });

  final String pcName;
  final Future<bool> Function(String action) sendAction;
  final void Function(int x, int y)? sendLaserPosition;

  @override
  State<PresentationPage> createState() => _PresentationPageState();
}

class _PresentationPageState extends State<PresentationPage>
    with WidgetsBindingObserver {
  bool _sending = false;
  bool _laserEnabled = false;
  int? _aimingPointer;
  Timer? _aimTimer;
  Offset? _pendingPosition;
  bool _releaseAfterCommand = false;
  String _status =
      'Open a presentation in Microsoft PowerPoint on the PC, then tap Start slide show. Uses your current connection.';
  String? _commandError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      setState(_releaseLaser);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _releaseLaser();
    super.dispose();
  }

  void _releaseLaser() {
    _aimTimer?.cancel();
    _aimTimer = null;
    _pendingPosition = null;
    _aimingPointer = null;
    if (_sending) {
      _releaseAfterCommand = true;
    } else if (_laserEnabled) {
      _laserEnabled = false;
      unawaited(_tryAction('laser-off'));
    }
  }

  Future<bool> _tryAction(String action) async {
    try {
      _commandError = null;
      return await widget.sendAction(action);
    } catch (error) {
      _commandError = error is StateError
          ? error.message.toString()
          : 'Could not send the command. Refresh the connection.';
      return false;
    }
  }

  Future<void> _send(String action) async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _status = 'Waiting for the PC…';
    });
    unawaited(HapticFeedback.selectionClick().catchError((Object _) {}));
    final accepted = await _tryAction(action);
    if (_releaseAfterCommand) {
      _releaseAfterCommand = false;
      if (_laserEnabled || action == 'laser-on') {
        _laserEnabled = false;
        unawaited(_tryAction('laser-off'));
      }
    } else if (action == 'laser-on') {
      _laserEnabled = accepted;
      if (!accepted) {
        // Windows may have enabled the laser before the reply was lost.
        unawaited(_tryAction('laser-off'));
      }
    } else if (accepted && (action == 'laser-off' || action == 'end')) {
      _laserEnabled = false;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _status = accepted
          ? 'Command accepted by the PC.'
          : (_commandError ??
                'No confirmation. Open PowerPoint on the PC, start the slide show, and try again.');
    });
  }

  void _aim(Offset position, Size size) {
    if (!_laserEnabled || _sending) return;
    _pendingPosition = Offset(
      (position.dx / size.width).clamp(0.0, 1.0),
      (position.dy / size.height).clamp(0.0, 1.0),
    );
    if (_aimTimer != null) return;
    _aimTimer = Timer.periodic(const Duration(milliseconds: 34), (timer) {
      if (!_laserEnabled || _sending || _aimingPointer == null) {
        _endAim();
      } else if (_pendingPosition != null) {
        _flushAim();
      }
    });
    _flushAim();
  }

  void _endAim() {
    _aimTimer?.cancel();
    _aimTimer = null;
    if (_pendingPosition != null) _flushAim();
    _pendingPosition = null;
  }

  void _flushAim() {
    final position = _pendingPosition!;
    _pendingPosition = null;
    widget.sendLaserPosition?.call(
      (position.dx * 1000).round(),
      (position.dy * 1000).round(),
    );
  }

  Widget _laserPad() => SizedBox(
    height: 148,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return RawGestureDetector(
          gestures: {
            EagerGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                  EagerGestureRecognizer.new,
                  (_) {},
                ),
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              if (_aimingPointer != null) return;
              _aimingPointer = event.pointer;
              _aim(event.localPosition, size);
            },
            onPointerMove: (event) {
              if (_aimingPointer == event.pointer) {
                _aim(event.localPosition, size);
              }
            },
            onPointerUp: (event) {
              if (_aimingPointer == event.pointer) {
                _aimingPointer = null;
                _endAim();
              }
            },
            onPointerCancel: (event) {
              if (_aimingPointer == event.pointer) {
                _aimingPointer = null;
                _endAim();
              }
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Center(
                child: Text('Touch and drag to aim on the slide'),
              ),
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Presentation Mode')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(widget.pcName, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(_status),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: _slideButton('Previous', Icons.arrow_back, 'previous'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _slideButton('Next', Icons.arrow_forward, 'next'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (widget.sendLaserPosition != null) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Laser pointer'),
              value: _laserEnabled,
              onChanged: _sending
                  ? null
                  : (enabled) => _send(enabled ? 'laser-on' : 'laser-off'),
            ),
            if (_laserEnabled) _laserPad(),
            const SizedBox(height: 12),
          ],
          OutlinedButton(
            onPressed: _sending ? null : () => _send('start'),
            child: const Text('Start slide show'),
          ),
          OutlinedButton(
            onPressed: _sending ? null : () => _send('end'),
            child: const Text('End slide show'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Back to touchpad'),
          ),
        ],
      ),
    ),
  );

  Widget _slideButton(String label, IconData icon, String action) =>
      FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size(0, 88)),
        onPressed: _sending ? null : () => _send(action),
        icon: Icon(icon),
        label: Text(label),
      );
}
