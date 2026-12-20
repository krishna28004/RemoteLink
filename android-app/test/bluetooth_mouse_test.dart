import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/core/bluetooth.dart';

void main() {
  testWidgets('pairing waits for a selected PC before mouse reports', (
    tester,
  ) async {
    const channel = MethodChannel('remotelink/mouse');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'list') {
        return calls.contains('pair') ? ['Test PC'] : <String>[];
      }
      if (call.method == 'connect') expect(call.arguments, 0);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: BluetoothButton())),
    );
    await tester.tap(find.byTooltip('Bluetooth mouse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pair as mouse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refresh paired PCs'));
    await tester.pumpAndSettle();
    expect(calls, ['list', 'pair', 'list']);
    await tester.tap(find.text('Test PC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Left click'));
    await tester.pumpAndSettle();
    expect(calls.skip(3), ['connect', 'report', 'report']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(calls.last, 'stop');
  });
}
