import 'dart:async';

import 'pad_style.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' as foundation;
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
  bool _pdf = false;
  final _touches = <int, Offset>{};
  double? _pinchDistance;
  String get _laserOn => _pdf ? 'pointer-on' : 'laser-on';
  String get _laserOff => _pdf ? 'pointer-off' : 'laser-off';
  bool _laserEnabled = false;
  int? _aimingPointer;
  Timer? _aimTimer;
  Offset? _pendingPosition;
  final _spot = foundation.ValueNotifier<Offset>(const Offset(.5, .25));
  bool _releaseAfterCommand = false;
  static const _slidesHint =
      'Open PowerPoint on your PC, then tap Start slide show.';
  static const _pdfHint =
      'Click inside the PDF on your PC. Use single-page view to move one page at a time.';
  String _status = _slidesHint;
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
    _spot.dispose();
    super.dispose();
  }

  void _releaseLaser() {
    _touches.clear();
    _pinchDistance = null;
    _aimTimer?.cancel();
    _aimTimer = null;
    _pendingPosition = null;
    _aimingPointer = null;
    if (_sending) {
      _releaseAfterCommand = true;
    } else if (_laserEnabled) {
      _laserEnabled = false;
      unawaited(_tryAction(_laserOff));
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
    // Acknowledgements may arrive after the route is popped, when Flutter
    // has detached the widget. Retain the sender for that final release.
    final sender = widget.sendAction;
    setState(() {
      _sending = true;
      _status = 'Waiting for the PC…';
    });
    unawaited(HapticFeedback.selectionClick().catchError((Object _) {}));
    final accepted = await _tryAction(action);
    if (_releaseAfterCommand) {
      _releaseAfterCommand = false;
      if (_laserEnabled || action == _laserOn) {
        _laserEnabled = false;
        unawaited(
          Future.sync(() => sender(_laserOff)).catchError((Object _) => false),
        );
      }
    } else if (action == _laserOn) {
      _laserEnabled = accepted;
      if (!accepted) {
        // Windows may have enabled the laser before the reply was lost.
        unawaited(_tryAction(_laserOff));
      }
    } else if (accepted &&
        (action == _laserOff || action == 'end' || action == 'start')) {
      _laserEnabled = false;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _status = accepted
          ? 'Command accepted by the PC.'
          : _pdf
          ? 'No confirmation. Check the PC connection and focus the PDF viewer.'
          : (_commandError ??
                'No confirmation. Open PowerPoint on the PC, start the slide show, and try again.');
    });
  }

  Future<void> _changeMode(bool pdf) async {
    if (_sending || pdf == _pdf) return;
    if (_laserEnabled) await _send(_laserOff);
    if (!mounted || _laserEnabled) return;
    _releaseLaser();
    setState(() {
      _pdf = pdf;
      _status = pdf ? _pdfHint : _slidesHint;
    });
  }

  // The pad shares one gesture surface. Once a pinch begins, keep aiming
  // suspended until the user lifts both fingers so the laser never jumps.
  void _pinch() {
    if (_touches.length != 2) return;
    final span = (_touches.values.first - _touches.values.last).distance;
    final base = _pinchDistance;
    if (base == null || base < 24) {
      _pinchDistance = span;
    } else if (!_sending && (span > base * 1.18 || span * 1.18 < base)) {
      _pinchDistance = span;
      unawaited(_send(span > base ? 'pdf-zoom-in' : 'pdf-zoom-out'));
    }
  }

  void _lift(int pointer) {
    _touches.remove(pointer);
    _pinchDistance = null;
    if (_aimingPointer == pointer) {
      _aimingPointer = null;
      _endAim();
    }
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
    _spot.value = position;
    _pendingPosition = null;
    widget.sendLaserPosition?.call(
      (position.dx * 1000).round(),
      (position.dy * 1000).round(),
    );
  }

  Widget _laserPad(double height) => SizedBox(
    height: height,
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
              if (_pdf) {
                _touches[event.pointer] = event.localPosition;
                if (_touches.length > 1) {
                  _aimingPointer = null;
                  _pendingPosition = null;
                  _endAim();
                  _pinch();
                  return;
                }
              }
              if (_aimingPointer != null) return;
              _aimingPointer = event.pointer;
              _aim(event.localPosition, size);
            },
            onPointerMove: (event) {
              if (_pdf && _touches.containsKey(event.pointer)) {
                _touches[event.pointer] = event.localPosition;
                _pinch();
              }
              if (_aimingPointer == event.pointer) {
                _aim(event.localPosition, size);
              }
            },
            onPointerUp: (event) => _lift(event.pointer),
            onPointerCancel: (event) => _lift(event.pointer),
            child: PadFace(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: Text(
                      _pdf
                          ? (_laserEnabled
                                ? 'Drag to aim · Pinch to zoom'
                                : 'Pinch to zoom')
                          : 'Touch and drag to aim on the slide',
                      style: const TextStyle(
                        color: frost,
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (_laserEnabled)
                    ValueListenableBuilder<Offset>(
                      valueListenable: _spot,
                      builder: (_, spot, child) => Align(
                        alignment: Alignment(spot.dx * 2 - 1, spot.dy * 2 - 1),
                        child: child,
                      ),
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.redAccent,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.red,
                              blurRadius: 10,
                              spreadRadius: 3,
                            ),
                          ],
                        ),
                        child: SizedBox.square(dimension: 12),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Presentation')),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final padHeight = (box.maxHeight - 366).clamp(148.0, 560.0);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.laptop_mac_outlined, size: 23),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.pcName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                    const Icon(Icons.circle, size: 8, color: amber),
                    const SizedBox(width: 8),
                    Text(_pdf ? 'PDF' : 'PowerPoint'),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [_modeTab('Slides', false), _modeTab('PDF', true)],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 43,
                          child: _slideButton(
                            'Previous',
                            Icons.arrow_back,
                            _pdf ? 'pdf-previous' : 'previous',
                          ),
                        ),
                        const SizedBox(width: 1),
                        Expanded(
                          flex: 57,
                          child: _slideButton(
                            'Next',
                            Icons.arrow_forward,
                            _pdf ? 'pdf-next' : 'next',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (widget.sendLaserPosition != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: amber,
                    activeThumbColor: frost,
                    title: const Text(
                      'Laser pointer',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    value: _laserEnabled,
                    onChanged: _sending
                        ? null
                        : (enabled) => _send(enabled ? _laserOn : _laserOff),
                  ),
                if (_laserEnabled || _pdf)
                  _laserPad(padHeight)
                else
                  SizedBox(
                    height: padHeight,
                    child: PadFace(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_slidesHint, textAlign: TextAlign.center),
                        ),
                      ),
                    ),
                  ),
                if (!_pdf)
                  Row(
                    children: [
                      Expanded(
                        child: _showKey(
                          'Start slide show',
                          Icons.play_arrow_outlined,
                          'start',
                        ),
                      ),
                      Expanded(
                        child: _showKey(
                          'End slide show',
                          Icons.stop_outlined,
                          'end',
                        ),
                      ),
                    ],
                  ),
                if (_status != _slidesHint || _laserEnabled)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _status,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );

  Widget _modeTab(String label, bool pdf) {
    final selected = pdf == _pdf;
    return Expanded(
      child: Semantics(
        selected: selected,
        child: InkWell(
          onTap: _sending ? null : () => _changeMode(pdf),
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.white24)),
            ),
            child: Stack(
              alignment: Alignment.center,
              fit: StackFit.expand,
              children: [
                Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: selected ? frost : Colors.white60,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      fontSize: 16,
                    ),
                  ),
                ),
                if (selected)
                  const Align(
                    alignment: Alignment.bottomCenter,
                    child: ColoredBox(
                      color: amber,
                      child: SizedBox(width: 64, height: 3),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _showKey(String label, IconData icon, String action) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: frost,
      minimumSize: const Size(0, 52),
      padding: const EdgeInsets.symmetric(horizontal: 5),
    ),
    onPressed: _sending ? null : () => _send(action),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 22, color: action == 'end' ? amber : null),
          const SizedBox(width: 6),
          Text(label),
        ],
      ),
    ),
  );

  Widget _slideButton(String label, IconData icon, String action) {
    final next = icon == Icons.arrow_forward;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: next
            ? titanium
            : const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xff49494b), Color(0xff2c2c2d)],
              ),
      ),
      child: FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 92),
          backgroundColor: Colors.transparent,
          foregroundColor: next ? graphite : frost,
          disabledForegroundColor: next ? Colors.black54 : Colors.white54,
          disabledBackgroundColor: Colors.transparent,
          shape: const RoundedRectangleBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        ),
        onPressed: _sending ? null : () => _send(action),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 30),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontWeight: next ? FontWeight.w800 : FontWeight.w500,
                fontSize: 17,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              height: 4,
              width: 24,
              decoration: BoxDecoration(
                color: next ? const Color(0xffffb500) : Colors.transparent,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
