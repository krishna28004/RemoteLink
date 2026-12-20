import 'package:material_ui/material_ui.dart';

import 'pad_style.dart';

/// A separate hit target keeps wheel drags out of touchpad gesture tracking.
class ScrollWheel extends StatefulWidget {
  const ScrollWheel({required this.onScroll, super.key});
  final ValueChanged<int> onScroll;

  @override
  State<ScrollWheel> createState() => _ScrollWheelState();
}

class _ScrollWheelState extends State<ScrollWheel> {
  static const _step = 18.0;
  int? _finger;
  double _travel = 0;
  double _phase = 0;

  void _release(PointerEvent event) {
    if (event.pointer != _finger) return;
    setState(() {
      _finger = null;
      _travel = 0;
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Mouse wheel',
    hint: 'Drag up or down to scroll',
    onScrollUp: () => widget.onScroll(1),
    onScrollDown: () => widget.onScroll(-1),
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (_finger == null) setState(() => _finger = event.pointer);
      },
      onPointerMove: (event) {
        if (event.pointer != _finger) return;
        final dy = event.localDelta.dy;
        setState(() => _phase = (_phase + dy) % 6);
        _travel -= dy;
        final steps = (_travel / _step).truncate();
        if (steps != 0) {
          _travel -= steps * _step;
          widget.onScroll(steps.clamp(-16, 16));
        }
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: SizedBox(
        width: 52,
        height: 122,
        child: RepaintBoundary(
          child: CustomPaint(painter: _Roller(_phase, _finger != null)),
        ),
      ),
    ),
  );
}

class _Roller extends CustomPainter {
  const _Roller(this.phase, this.active);
  final double phase;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.height < 16) return;
    final center = size.center(Offset.zero);
    final slot = Rect.fromCenter(
      center: center,
      width: 36,
      height: size.height - 8,
    );
    final shell = RRect.fromRectAndRadius(slot, const Radius.circular(17));
    canvas.drawRRect(
      shell.shift(const Offset(0, 1)),
      Paint()..color = const Color(0x55ffffff),
    );
    canvas.drawRRect(shell, Paint()..color = const Color(0xff101012));
    final body = slot.deflate(4);
    final roller = RRect.fromRectAndRadius(body, const Radius.circular(13));
    canvas.save();
    canvas.clipRRect(roller);
    canvas.drawRect(
      body,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0xff767679),
            Color(0xff343436),
            Color(0xff555558),
            Color(0xff242426),
            Color(0xff828285),
          ],
          stops: [0, .12, .46, .88, 1],
        ).createShader(body),
    );
    for (var y = body.top + phase; y < body.bottom; y += 6) {
      final rib = Rect.fromLTWH(body.left + 4, y, body.width - 8, 2);
      canvas.drawRect(
        rib.shift(const Offset(0, 1)),
        Paint()..color = const Color(0x66ffffff),
      );
      canvas.drawRect(rib, Paint()..color = const Color(0xff171719));
    }
    canvas.drawRect(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xfa08080a),
            Color(0x0008080a),
            Color(0x0008080a),
            Color(0xfa08080a),
          ],
          stops: [0, .36, .64, 1],
        ).createShader(body),
    );
    canvas.restore();
    final indicator = Paint()
      ..color = active ? amber : frost
      ..strokeWidth = active ? 3 : 2
      ..strokeCap = StrokeCap.round;
    for (final side in [-1.0, 1.0]) {
      canvas.drawLine(
        center + Offset(15 * side, 0),
        center + Offset(19 * side, 0),
        indicator,
      );
    }
  }

  @override
  bool shouldRepaint(_Roller oldDelegate) =>
      phase != oldDelegate.phase || active != oldDelegate.active;
}
