import 'package:flutter/foundation.dart' as flutter;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/core/lan_client.dart';
import 'package:remotelink_android/features/control/control_widgets.dart';

class _InputClient implements RemoteLinkInputClient {
  @override
  final flutter.ValueNotifier<String> screenStatus = flutter.ValueNotifier(
    "Request live screen",
  );
  @override
  final flutter.ValueNotifier<bool> screenShareActive = flutter.ValueNotifier(
    false,
  );
  @override
  final flutter.ValueNotifier<bool> presentationLaser = flutter.ValueNotifier(
    false,
  );

  @override
  bool get connected => true;

  @override
  bool get supportsScreenShare => false;

  @override
  RTCVideoRenderer? get screenRenderer => null;

  final commands = <String>[];
  final presentationActions = <String>[];
  final laserPositions = <(int, int)>[];

  @override
  bool send(String type, [Map<String, Object?> fields = const {}]) {
    commands.add(type);
    if (type == 'present' && fields['action'] is String) {
      presentationActions.add(fields['action'] as String);
    }
    return true;
  }

  @override
  Future<bool> sendPresentation(String action) async {
    presentationActions.add(action);
    return true;
  }

  @override
  void sendLaserPosition(int x, int y) {
    laserPositions.add((x, y));
  }

  @override
  void recordFrameDelay(double delayMs) {}

  @override
  void recordPointerSample() {}

  @override
  void recordPointerFrame({required int coalesced, required bool sent}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('touchpad and actions stay fixed while sending a drag', (
    tester,
  ) async {
    final client = _InputClient();
    // The WebSocket-only controller has no video renderer.
    await tester.binding.setSurfaceSize(const Size(320, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ControlSurface(
            client: client,
            pcName: 'long-pc-tunnel-address-used-on-a-small-device.example',
            sensitivity: 1,
            onPower: () {},
            onLeftClick: () {},
            onRightClick: () {},
            onKeyboard: () {},
          ),
        ),
      ),
    );

    final pad = find.byType(Touchpad);
    final start = tester.getRect(pad);
    final keys = find.text('Keyboard');
    final keyboardPosition = tester.getTopLeft(keys);
    await tester.dragFrom(start.center, const Offset(20, -80));
    await tester.pump(const Duration(milliseconds: 32));

    expect(client.commands, contains('move'));
    expect(client.commands, isNot(contains('click')));
    expect(tester.getRect(pad), start);
    expect(tester.getTopLeft(keys), keyboardPosition);
    expect(find.text('Connection diagnostics'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    client.screenShareActive.dispose();
    client.screenStatus.dispose();
    client.presentationLaser.dispose();
  });

  testWidgets('presentation panel sends slide and laser commands', (
    tester,
  ) async {
    final client = _InputClient();
    await tester.binding.setSurfaceSize(const Size(400, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PresentationPanel(client: client)),
      ),
    );

    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Previous'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Laser pointer: Off'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(client.presentationActions, ['next', 'previous', 'laser']);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    client.screenShareActive.dispose();
    client.screenStatus.dispose();
    client.presentationLaser.dispose();
  });
}
