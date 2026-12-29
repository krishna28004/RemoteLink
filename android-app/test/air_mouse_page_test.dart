import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/core/lan_client.dart';
import 'package:remotelink_android/features/control/air_mouse_page.dart';

class _ConnectedClient implements RemoteLinkInputClient, RecenterCapability {
  @override
  bool supportsRecenter = true;
  final sent = <String>[];
  @override
  bool send(String type, [Map<String, Object?> fields = const {}]) {
    sent.add(type);
    return true;
  }

  @override
  bool get connected => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('loads sensitivity and saves the adjusted value', (tester) async {
    const methods = MethodChannel('remotelink/air');
    const events = MethodChannel('remotelink/air/events');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return call.method == 'getSensitivity' ? 1.4 : true;
    });
    messenger.setMockMethodCallHandler(events, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(events, null);
    });
    final client = _ConnectedClient();
    await tester.pumpWidget(MaterialApp(home: AirMousePage(client: client)));
    await tester.pump();
    expect(find.text('Sensitivity'), findsOneWidget);
    expect(find.text('1.4×'), findsOneWidget);
    expect(find.text('Calibrate'), findsNothing);
    expect(find.text('Wrist scroll'), findsNothing);
    await tester.tap(find.text('Recenter'));
    await tester.pump();
    expect(client.sent.removeLast(), 'recenter');
    await tester.tap(find.byType(Slider));
    await tester.pump();
    expect(calls.any((call) => call.method == 'setSensitivity'), isTrue);
    Future<void> emit(String type, Object value) async {
      await messenger.handlePlatformMessage(
        events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          'type': type,
          'value': value,
        }),
        (_) {},
      );
      await tester.pump();
    }

    await emit('status', 'running');
    await emit('move', {'dx': 2, 'dy': 1});
    await emit('click', 'left');
    await emit('move', {'dx': 1, 'dy': 2});
    await emit('click', 'right');
    expect(client.sent, ['move', 'click', 'move', 'click']);
    expect(find.textContaining('Camera pointing'), findsNothing);
    await emit('scroll', 1);
    await emit('scroll', -1);
    expect(client.sent.sublist(4), ['scroll','scroll']);
    await tester.tap(find.text('Recenter'));
    await tester.pump();
    expect(client.sent.last, 'recenter');
    client.supportsRecenter = false;
    await tester.tap(find.text('Recenter'));
    await tester.pump();
    expect(find.textContaining('Update RemoteLink'), findsOneWidget);
    expect(client.sent.where((s) => s == 'recenter').length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('controls remain reachable on a compact phone', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: AirMousePage(client: _ConnectedClient())),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    await tester.ensureVisible(find.text('Start Air Mouse'));
    await tester.pump();
    expect(find.text('Start Air Mouse').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
