import 'dart:convert';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:remotelink_android/main.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/lan_client.dart';
import 'package:remotelink_android/core/trusted_pc_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const key = 'trusted_pcs_v1';
  const pc = TrustedPc(
    id: 'first',
    name: '192.168.1.2',
    origin: 'https://192.168.1.2:5078',
    certificatePem: 'first-cert',
    privateScalarHex: 'fixture',
  );
  test(
    'same LAN address in two homes keeps separate PCs after restart',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final second = TrustedPc.fromJson({
        ...pc.toJson(),
        'id': 'second',
        'certificatePem': 'second-cert',
      });
      final store = TrustedPcStore();
      await store.save([
        pc.withComputerName('Desk'),
        second.withComputerName('Laptop'),
      ]);
      await store.select('second');
      final reopened = TrustedPcStore();
      expect(await reopened.lastSelectedId(), 'second');
      final saved = await reopened.load();
      expect(saved.map((p) => p.name), ['Desk', 'Laptop']);
      expect(saved.last.certificatePem, 'second-cert');
      expect(saved.first.withComputerName('Other').name, 'Desk');
      await reopened.forget('second');
      expect((await reopened.load()).single.id, 'first');
    },
  );
  test(
    'one incomplete record survives edits without hiding good PCs',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        key: jsonEncode([
          {'id': 'incomplete'},
          pc.toJson(),
        ]),
      });
      final store = TrustedPcStore();
      expect((await store.load()).single.id, 'first');
      await store.forget('first');
      expect(jsonDecode((await const FlutterSecureStorage().read(key: key))!), [
        {'id': 'incomplete'},
      ]);
    },
  );
  testWidgets(
    'cancel startup lets a user choose another PC despite a late network callback',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        key: jsonEncode([pc.toJson()]),
      });
      const channel = MethodChannel('remotelink/network');
      final pending = Completer<String>();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) => pending.future);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const RemoteLinkApp());
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Stop connecting'));
      await tester.pump();
      pending.complete('Wi-Fi: internet validated');
      await tester.pumpAndSettle();
      expect(find.text('Stop connecting'), findsNothing);
      expect(find.text('Scan a QR for another PC'), findsOneWidget);
      expect(
        find.text('Disconnected. Select a saved PC to reconnect.'),
        findsOneWidget,
      );
    },
  );
  test('broken JSON is never overwritten', () async {
    FlutterSecureStorage.setMockInitialValues({key: '['});
    await expectLater(TrustedPcStore().save([pc]), throwsFormatException);
    expect(await const FlutterSecureStorage().read(key: key), '[');
  });
  test('missing or malformed names fall back to the address', () {
    for (final invalid in [null, 3, ' ', 'two\nlines', 'x' * 64]) {
      expect(RemoteLinkLanClient.computerName(invalid), isNull);
    }
    expect(RemoteLinkLanClient.computerName(' Work PC '), 'Work PC');
  });
}
