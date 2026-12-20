import 'package:material_ui/material_ui.dart';

const graphite = Color(0xff181819),
    frost = Color(0xfff6f6f6),
    amber = Color(0xffffc654),
    charcoal = Color(0xff353537);
const titanium = LinearGradient(
  colors: [Color(0xffbdbdc0), Color(0xfff5f5f5), Color(0xffcacacd)],
  stops: [0, .55, 1],
);

class PadGrid extends CustomPainter {
  const PadGrid();
  @override
  void paint(Canvas canvas, Size size) {
    final dots = Paint()..color = const Color(0x77ffffff);
    for (var x = size.width / 2 % 16 + 8; x < size.width - 6; x += 16) {
      for (var y = size.height / 2 % 16 + 8; y < size.height - 6; y += 16) {
        canvas.drawCircle(Offset(x, y), .7, dots);
      }
    }
    final line = Paint()
      ..color = const Color(0xff999999)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(.5),
        const Radius.circular(20),
      ),
      line,
    );
    line.color = frost;
    for (final edge in [
      Alignment.centerLeft,
      Alignment.centerRight,
      Alignment.topCenter,
      Alignment.bottomCenter,
    ]) {
      final start = edge.alongSize(size);
      final axis = Offset(edge.x, edge.y);
      canvas.drawLine(start - axis * 5, start - axis * 13, line);
    }
  }

  @override
  bool shouldRepaint(PadGrid oldDelegate) => false;
}

class PadFace extends StatelessWidget {
  const PadFace({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(20),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [charcoal, Color(0xff202021)],
        ),
      ),
      child: CustomPaint(
        painter: const PadGrid(),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: frost),
          child: child,
        ),
      ),
    ),
  );
}
