import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/features/control/live_desktop.dart';

void main() {
  final events = <String>[];
  Future<void> open(WidgetTester t, {bool enabled = true}) async {
    events.clear();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DesktopSurface(
            aspect: 2,
            viewHint: 'Window shared · View only',
            requestDesktop: () => events.add('request'),
            video: const ColoredBox(key: Key('video'), color: Colors.black),
            enabled: enabled,
            cursor: ValueNotifier<(double, double)?>((.25, .5)),
            send: (a, f) {
              events.add(
                a == 'click'
                    ? f['button'] as String
                    : a == 'move' || a == 'drag'
                    ? "$a ${f['dx']} ${f['dy']}"
                    : a,
              );
              return true;
            },
          ),
        ),
      ),
    );
  }

  testWidgets(
    'cursor follows PC position, swipes are relative and taps stay in place',
    (t) async {
      await open(t);
      expect(
        t.getCenter(find.byKey(const Key('cursor-ring'))),
        const Offset(200, 300),
      );
      final g = await t.startGesture(const Offset(520, 260));
      await g.moveBy(const Offset(32, -10));
      await g.up();
      await t.tapAt(const Offset(120, 330));
      await t.tap(find.byTooltip('Center pointer'));
      expect(events, ['move 32 -10', 'left', 'recenter']);
    },
  );
  testWidgets('reject bars, right click and double click', (t) async {
    await open(t);
    await t.tapAt(const Offset(400, 550));
    expect(events, isEmpty);
    await t.tapAt(const Offset(400, 300));
    await t.tapAt(const Offset(400, 300));
    final g = await t.startGesture(const Offset(200, 200));
    await g.up(timeStamp: const Duration(milliseconds: 700));
    expect(events, ['left', 'left', 'right']);
  });
  testWidgets('second tap drag releases on cancel', (t) async {
    await open(t);
    await t.tapAt(const Offset(400, 300));
    final g = await t.startGesture(const Offset(400, 300));
    await g.moveTo(
      const Offset(600, 300),
      timeStamp: const Duration(milliseconds: 35),
    );
    await g.cancel();
    expect(events, ['left', 'drag 200 0', 'drag-end']);
  });
  testWidgets('zoom preserves hit testing and fit restores size', (t) async {
    await open(t);
    final a = await t.startGesture(const Offset(300, 300));
    final b = await t.startGesture(const Offset(500, 300));
    await a.moveTo(const Offset(200, 300));
    await b.moveTo(const Offset(600, 300));
    await a.up();
    await b.up();
    await t.pump();
    expect(events, isEmpty);
    expect(t.getSize(find.byKey(const Key('video'))).width, 1600);
    await t.tapAt(const Offset(600, 300));
    expect(events, ['left']);
    await t.tap(find.byTooltip('Fit desktop'));
    await t.pump();
    expect(t.getSize(find.byKey(const Key('video'))).width, 800);
  });
  testWidgets('scroll does not click', (t) async {
    await open(t);
    final a = await t.startGesture(const Offset(300, 300));
    final b = await t.startGesture(const Offset(500, 300));
    await a.moveBy(const Offset(0, 28));
    await b.moveBy(const Offset(0, 28));
    await a.up();
    await b.up();
    expect(events.last, 'scroll');
    expect(events.length, 1);
  });
  testWidgets('window share stays view only', (t) async {
    await open(t, enabled: false);
    await t.tapAt(const Offset(400, 300));
    expect(events, isEmpty);
    expect(find.text('Window shared · View only'), findsOneWidget);
    await t.tap(find.text('Request entire desktop'));
    expect(events, ['request']);
  });
}
