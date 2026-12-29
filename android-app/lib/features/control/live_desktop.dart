import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/lan_client.dart';

class LiveDesktop extends StatefulWidget {
  const LiveDesktop({
    super.key,
    required this.client,
    required this.renderer,
    this.keyboard,
  });
  final RemoteLinkInputClient client;
  final RTCVideoRenderer renderer;
  final VoidCallback? keyboard;
  @override
  State<LiveDesktop> createState() => _LiveDesktopState();
}

class _LiveDesktopState extends State<LiveDesktop> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: ValueListenableBuilder<bool>(
      valueListenable: widget.client.screenShareActive,
      builder: (context, active, child) {
        if (!active) {
          return Center(
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Desktop unavailable · Back'),
            ),
          );
        }
        final renderer = widget.renderer;
        return ListenableBuilder(
          listenable: renderer,
          builder: (context, child) {
            final control = widget.client;
            final touch = control is DesktopControl
                ? control as DesktopControl
                : null;
            return DesktopSurface(
              aspect: renderer.value.aspectRatio,
              enabled: touch?.canTouchDesktop == true,
              cursor: touch?.desktopCursor,
              viewHint: touch?.desktopHint,
              requestDesktop: touch == null
                  ? null
                  : () {
                      if (touch.requestEntireDesktop()) {
                        Navigator.pop(context);
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Could not request desktop. Check your PC connection.',
                            ),
                          ),
                        );
                      }
                    },
              send: control.send,
              keyboard: widget.keyboard,
              video: RTCVideoView(renderer),
            );
          },
        );
      },
    ),
  );
}

// Rendering and hit testing share the same fitted and zoomed rectangle.
class DesktopSurface extends StatefulWidget {
  const DesktopSurface({
    super.key,
    required this.aspect,
    required this.video,
    required this.enabled,
    this.cursor,
    required this.send,
    this.viewHint,
    this.requestDesktop,
    this.keyboard,
  });
  final String? viewHint;
  final VoidCallback? requestDesktop;
  final double aspect;
  final Widget video;
  final bool enabled;
  final ValueListenable<(double, double)?>? cursor;
  final bool Function(String, Map<String, Object?>) send;
  final VoidCallback? keyboard;
  @override
  State<DesktopSurface> createState() => _DesktopSurfaceState();
}

class _DesktopSurfaceState extends State<DesktopSurface>
    with WidgetsBindingObserver {
  final fingers = <int, Offset>{};
  double zoom = 1, span = 0, scroll = 0;
  Offset pan = Offset.zero, origin = Offset.zero, center = Offset.zero;
  bool moved = false, multi = false, drag = false, locked = false;
  bool? pinch;
  Duration start = Duration.zero, lastDrag = Duration.zero;
  Offset? previousTap;
  Duration tapTime = Duration.zero;
  Timer? hide;
  bool show = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  void _schedule() {
    hide?.cancel();
    hide = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => show = false);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancel();
  }

  void _release() {
    if (drag) widget.send('drag-end', {});
    drag = false;
  }

  void _cancel() {
    _release();
    fingers.clear();
    previousTap = null;
  }

  @override
  void dispose() {
    hide?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _cancel();
    super.dispose();
  }

  Offset pending = Offset.zero;
  void _flushMotion() {
    if (!widget.enabled) {
      pending = Offset.zero;
      return;
    }
    final x = pending.dx.truncate().clamp(-512, 512);
    final y = pending.dy.truncate().clamp(-512, 512);
    if (x == 0 && y == 0) return;
    widget.send(drag ? 'drag' : 'move', {'dx': x, 'dy': y});
    pending -= Offset(x.toDouble(), y.toDouble());
  }

  void _down(PointerDownEvent e, Rect rect) {
    fingers[e.pointer] = e.localPosition;
    if (fingers.length == 1) {
      origin = e.localPosition;
      start = e.timeStamp;
      multi = moved = false;
      locked = !rect.contains(origin);
      pending = Offset.zero;
    } else {
      multi = true;
      _release();
      previousTap = null;
      pinch = null;
      scroll = 0;
      center = (fingers.values.first + fingers.values.last) / 2;
      span = (fingers.values.first - fingers.values.last).distance;
    }
  }

  Offset _bound(Offset p, Size size, Size fitted) {
    double limit(double v, double extent) =>
        extent <= 0 ? 0 : v.clamp(-extent, extent).toDouble();
    return Offset(
      limit(p.dx, (fitted.width * zoom - size.width) / 2),
      limit(p.dy, (fitted.height * zoom - size.height) / 2),
    );
  }

  void _move(PointerMoveEvent e, Rect rect, Size size, Size fitted) {
    final old = fingers[e.pointer];
    if (old == null) return;
    final p = e.localPosition;
    fingers[e.pointer] = p;
    if (multi) {
      if (fingers.length != 2) return;
      final a = fingers.values.first, b = fingers.values.last;
      final distance = (a - b).distance, mid = (a + b) / 2;
      final drift = mid - center;
      if (pinch == null) {
        if ((distance - span).abs() < 16 && drift.distance < 12) return;
        // Finger updates arrive separately, even for a parallel swipe.
        if ((distance - span).abs() < 32 &&
            drift.distance < 20 &&
            (distance - span).abs() > drift.distance * 1.5) {
          return;
        }
        pinch = (distance - span).abs() > drift.distance * 1.5;
      }
      if (pinch! && span > 0) {
        setState(() {
          final before = zoom;
          zoom = (zoom * distance / span).clamp(1.0, 4.0);
          final offset = center - size.center(Offset.zero);
          pan = _bound(
            offset + (pan - offset) * (zoom / before) + drift,
            size,
            fitted,
          );
        });
      } else if (zoom > 1) {
        setState(() => pan = _bound(pan + drift, size, fitted));
      } else if (widget.enabled) {
        scroll += drift.dy;
        final steps = (scroll / 22).truncate().clamp(-16, 16);
        if (steps != 0) {
          widget.send('scroll', {'x': 0, 'y': steps});
          scroll -= steps * 22;
        }
      }
      center = mid;
      span = distance;
      return;
    }
    if (locked) return;
    if (!widget.enabled) {
      if (zoom > 1) setState(() => pan = _bound(pan + p - old, size, fitted));
      return;
    }
    if (!moved) {
      if ((p - origin).distance <= 5) return;
      moved = true;
      drag =
          previousTap != null &&
          (origin - previousTap!).distance < 32 &&
          (start - tapTime).inMilliseconds < 350;
      previousTap = null;
      pending = (p - origin) / zoom;
    } else {
      pending += (p - old) / zoom;
    }
    if ((e.timeStamp - lastDrag).inMilliseconds >= 16) {
      _flushMotion();
      lastDrag = e.timeStamp;
    }
  }

  void _up(PointerUpEvent e, Rect rect) {
    if (fingers.remove(e.pointer) == null || multi || locked || !widget.enabled) {
      return;
    }
    if (moved) {
      _flushMotion();
      _release();
      return;
    }
    if (!rect.contains(e.localPosition)) return;
    final right = (e.timeStamp - start).inMilliseconds >= 500;
    final sent = widget.send('click', {'button': right ? 'right' : 'left'});
    previousTap = sent && !right ? e.localPosition : null;
    tapTime = e.timeStamp;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final size = c.biggest;
      final valid = widget.aspect > 0 && widget.aspect.isFinite;
      final fitted = applyBoxFit(
        BoxFit.contain,
        Size(valid ? widget.aspect : 1, 1),
        size,
      ).destination;
      final rect = Rect.fromCenter(
        center: size.center(_bound(pan, size, fitted)),
        width: fitted.width * zoom,
        height: fitted.height * zoom,
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          if (valid) Positioned.fromRect(rect: rect, child: widget.video),
          if (valid && widget.enabled && widget.cursor != null)
            Positioned.fill(
              child: IgnorePointer(
                child: ValueListenableBuilder<(double, double)?>(
                  valueListenable: widget.cursor!,
                  builder: (_, point, child) {
                    if (point == null) return const SizedBox.shrink();
                    final tip = Offset(
                      rect.left + point.$1 * rect.width,
                      rect.top + point.$2 * rect.height,
                    );
                    return Stack(
                      children: [
                        Positioned(
                          left: tip.dx - 16,
                          top: tip.dy - 16,
                          child: child!,
                        ),
                      ],
                    );
                  },
                  child: const SizedBox.square(
                    key: Key('cursor-ring'),
                    dimension: 32,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.fromBorderSide(
                          BorderSide(width: 2, color: Color(0xffffc857)),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black54,
                            blurRadius: 3,
                            blurStyle: BlurStyle.outer,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (valid)
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => _down(e, rect),
              onPointerMove: (e) => _move(e, rect, size, fitted),
              onPointerUp: (e) => _up(e, rect),
              onPointerCancel: (_) => _cancel(),
            ),
          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              child: Material(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(20),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: show ? 'Hide controls' : 'Show controls',
                      icon: Icon(
                        show ? Icons.expand_less : Icons.more_horiz,
                        color: const Color(0xffffc857),
                      ),
                      onPressed: () {
                        setState(() => show = !show);
                        _schedule();
                      },
                    ),
                    if (show) ...[
                      IconButton(
                        tooltip: 'Exit full screen',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.fullscreen_exit),
                      ),
                      if (widget.enabled)
                        IconButton(
                          tooltip: 'Center pointer',
                          icon: const Icon(Icons.gps_fixed),
                          onPressed: () {
                            _cancel();
                            setState(() {
                              zoom = 1;
                              pan = Offset.zero;
                            });
                            widget.send('recenter', {});
                          },
                        ),
                      if (widget.keyboard != null)
                        IconButton(
                          tooltip: 'Keyboard',
                          onPressed: widget.keyboard,
                          icon: const Icon(Icons.keyboard_outlined),
                        ),
                      IconButton(
                        tooltip: 'Fit desktop',
                        onPressed: () => setState(() {
                          zoom = 1;
                          pan = Offset.zero;
                        }),
                        icon: const Icon(Icons.fit_screen),
                      ),
                      IconButton(
                        tooltip: 'Gestures',
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('Live desktop'),
                            content: Text(
                              !widget.enabled
                                  ? 'On the PC choose Share entire desktop, then Entire Screen. Use one active display.'
                                  : 'Slide to move the pointer. Tap anywhere on the desktop to click at the pointer. Hold for right-click. Double tap and drag to move items. Two fingers scroll, or pan while zoomed. Pinch to zoom. Use the target icon to center the pointer.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Close'),
                              ),
                            ],
                          ),
                        ),
                        icon: const Icon(Icons.help_outline),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (!widget.enabled)
            Positioned(
              bottom: 8,
              left: 12,
              right: 12,
              child: SafeArea(
                top: false,
                child: Center(
                  child: Material(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        children: [
                          Text(
                            widget.viewHint ?? 'View only',
                            style: const TextStyle(color: Colors.white),
                          ),
                          if (widget.requestDesktop != null)
                            TextButton(
                              onPressed: widget.requestDesktop,
                              child: const Text('Request entire desktop'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
