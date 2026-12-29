import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/features/control/keyboard_sheet.dart';

void main() {
  testWidgets('draft wraps and one-shot shortcuts preserve text', (
    tester,
  ) async {
    final draft = TextEditingController();
    addTearDown(draft.dispose);
    final commands = <Object?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KeyboardSheet(
            draft: draft,
            send: (type, fields) {
              commands.add(fields[type]);
              return true;
            },
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).maxLines, greaterThan(1));
    await tester.enterText(field, 'draft');
    await tester.tap(find.text('Ctrl'));
    await tester.pump();
    await tester.enterText(field, 'c');
    await tester.pump();
    expect(draft.text, 'draft');
    await tester.tap(find.text('Shift'));
    await tester.pump();
    await tester.tap(find.text('↑'));
    await tester.pump();
    await tester.tap(find.text('Tab'));
    await tester.pump();
    await tester.tap(find.byTooltip('Send text'));
    await tester.pump();
    expect(commands, ['Ctrl+C', 'Shift+ArrowUp', 'Tab', 'draft']);
    expect(draft.text, isEmpty);
    await tester.tap(find.byTooltip('More keys'));
    await tester.pump();
    expect(find.text('F12'), findsOneWidget);
  });
  testWidgets('controls remain reachable on a compact phone', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final draft = TextEditingController();
    addTearDown(draft.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: MediaQuery(
            data: const MediaQueryData(
              viewInsets: EdgeInsets.only(bottom: 280),
            ),
            child: KeyboardSheet(draft: draft, send: (_, _) => true),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Keyboard'), findsOneWidget);
    expect(find.byTooltip('Send text').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('More keys'));
    await tester.pump();
    await tester.ensureVisible(find.text('F12'));
    await tester.pump();
    expect(find.text('F12').hitTestable(), findsOneWidget);
  });
}
