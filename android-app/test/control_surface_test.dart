import 'package:flutter/foundation.dart' as flutter;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/core/lan_client.dart';
import 'package:remotelink_android/features/control/control_widgets.dart';
import 'package:remotelink_android/features/control/scroll_wheel.dart';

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
  final scrolls = <Map<String, Object?>>[];
  final keys = <Object?>[];
  final presentationActions = <String>[];
  final laserPositions = <(int, int)>[];

  @override
  bool send(String type, [Map<String, Object?> fields = const {}]) {
    commands.add(type);
    if (type == 'scroll') scrolls.add(fields);
    if (type == 'key') keys.add(fields['key']);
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
  testWidgets('Home wheel scrolls both ways without moving or clicking', (
    tester,
  ) async {
    final client = _InputClient();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ControlSurface(
            client: client,
            pcName: 'Studio PC',
            sensitivity: 1,
            onLeftClick: () {},
            onRightClick: () {},
            onKeyboard: () {},
          ),
        ),
      ),
    );
    final pad = tester.getRect(find.byType(Touchpad));
    expect(tester.getCenter(find.text('Screen')).dy, lessThan(pad.top));
    expect(find.text('Laser'), findsNothing);
    expect(tester.getCenter(find.text('Scroll')).dy, lessThan(pad.top));
    final wheel = find.byType(ScrollWheel);
    expect(wheel, findsNothing);
    await tester.tap(find.byType(Switch).last);
    await tester.pump();
    expect(tester.getCenter(wheel).dx, lessThan(pad.center.dx));
    final finger = await tester.startGesture(tester.getCenter(wheel));
    await finger.moveBy(const Offset(0, -36));
    await finger.moveBy(const Offset(0, 54));
    await finger.up();
    await tester.tap(wheel);
    await tester.pump(const Duration(milliseconds: 40));
    expect(client.scrolls, [
      {'x': 0, 'y': 2},
      {'x': 0, 'y': -3},
    ]);
    expect(client.commands, ['scroll', 'scroll']);
    expect(client.presentationActions, isEmpty);
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(find.byType(DesktopPreviewPanel), findsOneWidget);
    expect(wheel, findsOneWidget);
    await tester.tap(find.byType(Switch).last);
    await tester.pump();
    expect(wheel, findsNothing);
    expect(find.byType(DesktopPreviewPanel), findsOneWidget);
  });
  testWidgets('wheel discards cancelled motion and leaves the pad usable', (
    tester,
  ) async {
    final client = _InputClient();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Touchpad(client: client, sensitivity: 1, showWheel: true),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(ScrollWheel));
    final first = await tester.startGesture(center);
    await first.moveBy(const Offset(0, 15));
    await first.cancel();
    final second = await tester.startGesture(center);
    await second.moveBy(const Offset(0, 8));
    await second.up();
    expect(client.commands, isEmpty);
    await tester.drag(find.byType(Touchpad), const Offset(50, 0));
    await tester.pump(const Duration(milliseconds: 32));
    expect(client.commands, isNotEmpty);
    expect(client.commands, everyElement('move'));
  });

  testWidgets('touchpad stays usable in portrait and landscape', (
    tester,
  ) async {
    final client = _InputClient();
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final taps = <String>[];
    for (final size in [const Size(360, 720), const Size(720, 360)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(title: const Text('RemoteLink')),
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: ControlSurface(
                client: client,
                pcName: 'Studio PC',
                sensitivity: 1,
                onLeftClick: () => taps.add('left'),
                onRightClick: () => taps.add('right'),
                onKeyboard: () => taps.add('keyboard'),
              ),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(Touchpad)).height, greaterThan(100));
      expect(find.byType(DesktopPreviewPanel), findsNothing);
      if (find.byType(ScrollWheel).evaluate().isEmpty) {
        await tester.tap(find.byType(Switch).last);
        await tester.pump();
      }
      expect(find.byType(ScrollWheel), findsOneWidget);
      await tester.tap(find.text('Left'));
      await tester.tap(find.text('Right'));
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(taps, ['left', 'right', 'keyboard', 'left', 'right', 'keyboard']);
  });
  testWidgets('two fingers zoom without clicks or scrolling', (tester) async {
    final client = _InputClient();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ControlSurface(
            client: client,
            pcName: 'PC',
            sensitivity: 1,
            onLeftClick: () {},
            onRightClick: () {},
            onKeyboard: () {},
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(Touchpad));
    final a = await tester.startGesture(center - const Offset(40, 0));
    final b = await tester.startGesture(center + const Offset(40, 0));
    await a.moveBy(const Offset(-16, 0));
    await b.moveBy(const Offset(16, 0));
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 32));
    expect(client.keys, ['Ctrl+Plus']);
    expect(client.commands, ['key']);
  });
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
            onLeftClick: () {},
            onRightClick: () {},
            onKeyboard: () {},
          ),
        ),
      ),
    );

    final pad = find.byType(Touchpad);
    final start = tester.getRect(pad);
    final keys = find.byIcon(Icons.keyboard_outlined);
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
