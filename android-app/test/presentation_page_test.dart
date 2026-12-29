import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/features/control/presentation_page.dart';

void main() {
  testWidgets(
    'slide controls stay above the pad when switching laser and PDF',
    (tester) async {
      final slideActions = <String>[];
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: PresentationPage(
            pcName: 'Studio PC',
            sendAction: (action) async {
              slideActions.add(action);
              return true;
            },
            sendLaserPosition: (_, _) {},
          ),
        ),
      );
      final next = find.widgetWithText(FilledButton, 'Next');
      final before = tester.getRect(next);
      expect(
        before.width,
        greaterThan(
          tester.getSize(find.widgetWithText(FilledButton, 'Previous')).width,
        ),
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(tester.getRect(next), before);
      expect(
        tester.getTopLeft(find.text('Touch and drag to aim on the slide')).dy,
        greaterThan(before.bottom),
      );
      expect(
        tester.getBottomLeft(find.text('End slide show')).dy,
        lessThan(568),
      );
      await tester.tap(find.text('PDF'));
      await tester.pumpAndSettle();
      expect(tester.getRect(next), before);
      expect(slideActions, ['laser-on', 'laser-off']);
      expect(find.text('Laser pointer'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Pinch to zoom')).dy,
        greaterThan(before.bottom),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'leaving Slides while enabling the laser releases it after acknowledgement',
    (tester) async {
      final actions = <String>[];
      final enabled = Completer<bool>();
      await tester.pumpWidget(
        MaterialApp(
          home: PresentationPage(
            pcName: 'Office PC',
            sendAction: (action) {
              actions.add(action);
              return action == 'laser-on' ? enabled.future : Future.value(true);
            },
            sendLaserPosition: (_, _) {},
          ),
        ),
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpWidget(const SizedBox());
      enabled.complete(true);
      await tester.pump();
      expect(actions, ['laser-on', 'laser-off']);
    },
  );

  testWidgets('PDF navigation, pinch and pointer stay separate from slides', (
    tester,
  ) async {
    final actions = <String>[];
    final positions = <(int, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: PresentationPage(
          pcName: 'Office PC',
          sendAction: (action) async {
            actions.add(action);
            return true;
          },
          sendLaserPosition: (x, y) => positions.add((x, y)),
        ),
      ),
    );
    await tester.tap(find.text('PDF'));
    await tester.pumpAndSettle();
    expect(find.text('Start slide show'), findsNothing);
    for (final label in ['Next', 'Previous']) {
      await tester.tap(find.text(label));
      await tester.pump();
    }
    final center = tester.getCenter(find.text('Pinch to zoom'));
    final left = await tester.startGesture(center - const Offset(40, 0));
    final right = await tester.startGesture(center + const Offset(40, 0));
    await right.moveBy(const Offset(30, 0));
    await tester.pump();
    await right.moveBy(const Offset(-30, 0));
    await tester.pump();
    await left.up();
    await right.up();
    expect(positions, isEmpty);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('Laser pointer'), findsNothing);
    await tester.tapAt(center);
    await tester.dragFrom(center, const Offset(40, 10));
    await tester.pump();
    expect(positions, isEmpty);
    await tester.tap(find.text('Slides'));
    await tester.pumpAndSettle();
    expect(actions, [
      'pdf-next',
      'pdf-previous',
      'pdf-zoom-in',
      'pdf-zoom-out',
    ]);
    expect(find.text('Laser pointer'), findsOneWidget);
    expect(find.text('Start slide show'), findsOneWidget);
  });

  testWidgets('presentation sends each tap once and waits for the PC reply', (
    tester,
  ) async {
    final actions = <String>[];
    final pending = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: PresentationPage(
          pcName: 'Office PC',
          sendAction: (action) {
            actions.add(action);
            return pending.future;
          },
        ),
      ),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    await tester.pump();
    expect(actions, ['next']);
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    expect(actions, ['next']);
    pending.complete(true);
    await tester.pump();
    expect(find.text('Command accepted by the PC.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Previous'));
    await tester.pump();
    expect(actions, ['next', 'previous']);
  });

  testWidgets('laser waits for confirmation and aims inside the slide', (
    tester,
  ) async {
    final actions = <String>[];
    final positions = <(int, int)>[];
    final confirmation = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: PresentationPage(
          pcName: 'Office PC',
          sendAction: (action) {
            actions.add(action);
            return action == 'laser-on'
                ? confirmation.future
                : Future.value(true);
          },
          sendLaserPosition: (x, y) => positions.add((x, y)),
        ),
      ),
    );
    final pointerSwitch = find.byType(SwitchListTile);
    final padLabel = find.text('Touch and drag to aim on the slide');
    await tester.tap(pointerSwitch);
    await tester.pump();
    expect(actions, ['laser-on']);
    expect(padLabel, findsNothing);
    confirmation.complete(true);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(pointerSwitch).value, isTrue);
    final center = tester.getCenter(padLabel);
    final gesture = await tester.startGesture(center);
    await gesture.moveBy(const Offset(26, 24));
    await tester.pump(const Duration(milliseconds: 35));
    expect(positions.first, (500, 500));
    expect(positions.last.$1, greaterThan(500));
    expect(positions.last.$2, greaterThan(500));
    await gesture.up();
    await tester.tap(pointerSwitch);
    await tester.pump();
    expect(actions, ['laser-on', 'laser-off']);
    expect(padLabel, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
