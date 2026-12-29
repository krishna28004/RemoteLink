import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:remotelink_android/main.dart';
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
    expect(calls.skip(3), ['connect', 'preferred', 'report', 'report']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(calls.last, 'stop');
  });

  for (final offline in [true, false]) {
    testWidgets('saved Bluetooth startup when offline=$offline', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      final messenger = t.binding.defaultBinaryMessenger;
      const mouse = MethodChannel('remotelink/mouse');
      const network = MethodChannel('remotelink/network');
      final calls = <String>[];
      messenger.setMockMethodCallHandler(
        network,
        (call) async =>
            offline ? 'No active network' : 'Wi-Fi: internet not validated',
      );
      messenger.setMockMethodCallHandler(mouse, (call) async {
        calls.add(call.method);
        if (call.method == 'available') return true;
        if (call.method == 'connectSaved') return 'Office PC';
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(mouse, null);
        messenger.setMockMethodCallHandler(network, null);
      });
      await t.pumpWidget(const RemoteLinkApp());
      await t.pumpAndSettle();
      if (!offline) {
        expect(calls, isEmpty);
        expect(find.text('Bluetooth mouse · Offline'), findsOneWidget);
        return;
      }
      expect(calls, ['available', 'connectSaved']);
      expect(find.text('Office PC'), findsOneWidget);
      await t.tap(find.text('Auto-connect offline'));
      await t.pumpAndSettle();
      expect(calls.last, 'remember');
      await t.pageBack();
      await t.pumpAndSettle();
      expect(calls.last, 'stop');
    });
  }

  testWidgets('disabled Bluetooth offers settings without sending input', (
    t,
  ) async {
    const mouse = MethodChannel('remotelink/mouse');
    final messenger = t.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(mouse, (call) async {
      calls.add(call.method);
      if (call.method == 'list') throw PlatformException(code: 'disabled');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(mouse, null));
    await t.pumpWidget(
      const MaterialApp(home: Scaffold(body: BluetoothButton())),
    );
    await t.tap(find.byTooltip('Bluetooth mouse'));
    await t.pumpAndSettle();
    expect(find.text('Turn on Bluetooth to find paired PCs.'), findsOneWidget);
    await t.tap(find.text('Bluetooth settings'));
    await t.pumpAndSettle();
    expect(calls, ['list', 'stop', 'settings']);
  });

  testWidgets(
    'offline reconnect retries the chosen PC only once and stops sending on loss',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      const channel = MethodChannel('remotelink/mouse');
      var attempts = 0;
      final reports = <List<int>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'connectSaved') {
          if (++attempts > 1) throw PlatformException(code: 'timeout');
          return 'Desk';
        }
        if (call.method == 'report') {
          reports.add((call.arguments as List<int>).toList());
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: BluetoothButton())),
      );
      BluetoothButton.open(
        t.element(find.byType(BluetoothButton)),
        automatic: true,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Right click'));
      await t.pumpAndSettle();
      expect(reports, [
        [2, 0, 0, 0],
        [0, 0, 0, 0],
      ]);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('disconnected'),
        ),
        (_) {},
      );
      await t.pump();
      expect(find.text('Right click'), findsNothing);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(find.textContaining('PC did not respond'), findsOneWidget);
      await t.pump(const Duration(minutes: 1));
      expect(attempts, 2);
      expect(reports.length, 2);
    },
  );

  testWidgets(
    'Windows setup waits for HID, retries in place and never sends before ready',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      const channel = MethodChannel('remotelink/mouse');
      final connected = Completer<String>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'list') return ['Desk'];
        if (call.method == 'connect') return connected.future;
        if (call.method == 'retryHost') connected.complete('Desk');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: BluetoothButton())),
      );
      await t.tap(find.byTooltip('Bluetooth mouse'));
      await t.pumpAndSettle();
      await t.tap(find.text('Desk'));
      await t.pump();
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('windowsSetup'),
        ),
        (_) {},
      );
      await t.pumpAndSettle();
      expect(find.text('Left click'), findsNothing);
      expect(calls, ['list', 'connect']);
      await t.tap(find.text('Connect again'));
      await t.pumpAndSettle();
      expect(calls, ['list', 'connect', 'retryHost', 'preferred']);
      expect(find.text('Left click'), findsOneWidget);
    },
  );
}
