import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/features/control/control_widgets.dart';

void main() {
  testWidgets('first setup explains Windows approval and opens the scanner', (
    tester,
  ) async {
    var scans = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FirstPcSetup(onScan: () => scans++)),
      ),
    );

    expect(find.textContaining('Pair Device'), findsOneWidget);
    expect(find.textContaining('approve on Windows'), findsOneWidget);
    await tester.tap(find.text('Scan PC QR code'));
    expect(scans, 1);
  });
}
