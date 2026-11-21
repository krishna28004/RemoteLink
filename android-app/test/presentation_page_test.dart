import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/features/control/presentation_page.dart';

void main() {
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
