import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remotelink_android/core/lan_client.dart';
import 'package:remotelink_android/core/trusted_pc_store.dart';
import 'package:remotelink_android/core/wake_on_lan.dart';
import 'package:remotelink_android/features/control/control_widgets.dart';
import 'package:remotelink_android/features/control/keyboard_sheet.dart';
import 'package:remotelink_android/features/control/presentation_page.dart';
import 'package:remotelink_android/main.dart';

class _Session implements RemoteLinkLanClient, ScreenRequestState {
  @override
  bool connected = false;
  @override
  void Function(LinkEvent)? onLinkEvent;
  @override
  final void Function(String) onStatus;
  _Session(this.onStatus);
  final ready = Completer<void>();
  final commands = <String>[];
  bool closed = false;
  @override
  String? get pcName => null;
  @override
  bool supportsScreenShare = false;
  @override
  bool screenRequested = false;
  @override
  final ValueNotifier<String> screenStatus = ValueNotifier(
    'Request live screen',
  );
  @override
  final screenShareActive = ValueNotifier(false);
  @override
  Null get screenRenderer => null;
  @override
  bool requestScreenShare() {
    commands.add('screen');
    screenRequested = true;
    screenStatus.value = 'Waiting for Windows';
    return true;
  }

  @override
  int? get pendingPingMs => null;
  @override
  double? get lastRtt => null;
  @override
  bool get supportsDrag => false;
  @override
  final presentationLaser = ValueNotifier(false);
  @override
  Future<void> authenticateDevice({
    required String id,
    required Future<String> Function(String) signChallenge,
  }) async {}
  @override
  Future<void> connect() async {
    await ready.future;
    connected = !closed;
  }

  @override
  Future<void> close() async {
    closed = true;
    connected = false;
  }

  @override
  bool send(String type, [Map<String, Object?> fields = const {}]) {
    commands.add(type);
    return true;
  }

  @override
  void recordPointerSample() {}
  @override
  void recordFrameDelay(double ms) {}
  @override
  void recordPointerFrame({required int coalesced, required bool sent}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  void event(LinkEvent event) {
    connected = event == LinkEvent.restored;
    onLinkEvent?.call(event);
  }
}

void main() {
  late List<_Session> sessions;
  late String network;
  Future<void> open(WidgetTester t, {bool saved = true}) async {
    sessions = [];
    network = saved ? 'Wi-Fi: internet validated' : 'No active network';
    FlutterSecureStorage.setMockInitialValues({});
    if (saved) {
      await TrustedPcStore().save([
        const TrustedPc(
          id: 'local',
          name: 'Studio',
          origin: 'https://pc.invalid',
          certificatePem: null,
          privateScalarHex: 'unused',
        ),
      ]);
    }
    final messenger = t.binding.defaultBinaryMessenger;
    const net = MethodChannel('remotelink/network');
    messenger.setMockMethodCallHandler(net, (call) async => network);
    addTearDown(() => messenger.setMockMethodCallHandler(net, null));
    await t.pumpWidget(
      MaterialApp(
        home: RemoteLinkHome(
          createLanClient: (link, {required onStatus}) {
            final session = _Session(onStatus);
            sessions.add(session);
            return session;
          },
        ),
      ),
    );
    await t.pump();
    await t.pump();
    await t.pump();
  }

  Future<void> enter(WidgetTester t) async {
    await t.tap(find.text('Continue offline'));
    await t.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.byType(Touchpad), findsNothing);
  }

  testWidgets(
    'first launch offline keeps controls visible, disabled and accessible',
    (t) async {
      await open(t, saved: false);
      await enter(t);
      expect(
        t
            .widgetList<Switch>(find.byType(Switch))
            .every((s) => s.onChanged == null),
        isTrue,
      );
      expect(
        find.bySemanticsLabel(RegExp('Touchpad unavailable')),
        findsOneWidget,
      );
      await t.tap(find.text('Left'));
      await t.tap(find.byIcon(Icons.keyboard_outlined));
      await t.pump();
      expect(find.byType(KeyboardSheet), findsNothing);
      await t.tap(find.byTooltip('Controls menu'));
      await t.pumpAndSettle();
      expect(
        t.widget<ListTile>(find.widgetWithText(ListTile, 'Air Mouse')).enabled,
        isFalse,
      );
      expect(
        t.widget<ListTile>(find.widgetWithText(ListTile, 'PC power')).enabled,
        isFalse,
      );
      expect(t.widget<Slider>(find.byType(Slider)).onChanged, isNotNull);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
      expect(find.text('Scan PC QR code'), findsOneWidget);
      expect(sessions, isEmpty);
    },
  );

  testWidgets('offline cancels startup and ignores stale ready and resume', (
    t,
  ) async {
    await open(t);
    final old = sessions.single;
    await enter(t);
    old.ready.complete();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(seconds: 10));
    expect(old.closed, isTrue);
    expect(sessions, hasLength(1));
    expect(find.text('Reconnect'), findsOneWidget);
    await t.tap(find.text('Reconnect'));
    await t.pump();
    expect(find.text('Connecting'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(sessions.last.closed, isTrue);
    sessions.last.ready.complete();
    await t.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets(
    'disconnect retires keyboard, stale callbacks and draft before reconnect',
    (t) async {
      await open(t);
      final old = sessions.single;
      old.ready.complete();
      await t.pumpAndSettle();
      expect(find.byType(Touchpad), findsOneWidget);
      old.onStatus('Disconnected from PC');
      await t.pump();
      expect(find.byType(Touchpad), findsOneWidget);
      await t.tap(find.byIcon(Icons.keyboard_outlined));
      await t.pumpAndSettle();
      final keyboard = t.widget<KeyboardSheet>(find.byType(KeyboardSheet));
      keyboard.draft.text = 'private draft';
      old.event(LinkEvent.lost);
      await t.pumpAndSettle();
      expect(find.byType(KeyboardSheet), findsNothing);
      expect(keyboard.draft.text, isEmpty);
      expect(find.text('Reconnecting'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(sessions, hasLength(2));
      sessions.last.ready.complete();
      await t.pumpAndSettle();
      expect(keyboard.send('key', {'key': 'Tab'}), isFalse);
      old.event(LinkEvent.lost);
      await t.tap(find.text('Left'));
      await t.pump();
      expect(sessions.last.commands, ['click']);
      expect(old.commands, isEmpty);
    },
  );

  testWidgets('loss mid-gesture never replays input on transport recovery', (
    t,
  ) async {
    await open(t);
    final client = sessions.single;
    client.ready.complete();
    await t.pumpAndSettle();
    final finger = await t.startGesture(t.getCenter(find.byType(Touchpad)));
    client.event(LinkEvent.suspended);
    await t.pump();
    expect(find.byType(Touchpad), findsNothing);
    client.event(LinkEvent.restored);
    await t.pump();
    await finger.up();
    await t.pump();
    expect(client.commands, isEmpty);
    expect(find.byType(Touchpad), findsOneWidget);
  });

  testWidgets('manual disconnect blocks stale tools and automatic reconnect', (
    t,
  ) async {
    await open(t);
    final client = sessions.single;
    client.ready.complete();
    await t.pumpAndSettle();
    final previous = t.widget<Touchpad>(find.byType(Touchpad)).client;
    await t.tap(find.byTooltip('Controls menu'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Disconnect'));
    await t.tap(find.text('Disconnect'));
    await t.pumpAndSettle();
    client.event(LinkEvent.restored);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(minutes: 2));
    expect(find.text('Disconnected'), findsOneWidget);
    expect(sessions, hasLength(1));
    expect(previous.send('move'), isFalse);
    expect(previous.send('scroll'), isFalse);
    expect(previous.requestScreenShare(), isFalse);
    expect(previous.stopScreenShare(), isFalse);
    expect(await previous.requestSleep(), isFalse);
    expect(await previous.sendPresentation('next'), isFalse);
    previous.sendLaserPosition(1, 1);
    expect(client.commands, isEmpty);
  });

  testWidgets('recovery before repaint cannot reactivate old controls', (
    t,
  ) async {
    await open(t);
    final client = sessions.single;
    client.ready.complete();
    await t.pumpAndSettle();
    final previous = t.widget<Touchpad>(find.byType(Touchpad)).client;
    client.event(LinkEvent.suspended);
    client.event(LinkEvent.restored);
    expect(previous.send('click'), isFalse);
    await t.pump();
    final fresh = t.widget<Touchpad>(find.byType(Touchpad)).client;
    expect(fresh.send('click'), isTrue);
    expect(client.commands, ['click']);
  });

  testWidgets('saved PC stays offline without network and offers help', (
    t,
  ) async {
    await open(t);
    await enter(t);
    network = 'No active network';
    await t.tap(find.text('Reconnect'));
    await t.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.textContaining('Choose Bluetooth'), findsOneWidget);
    expect(sessions, hasLength(1));
    await t.tap(find.byTooltip('Controls menu'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Connection help'));
    await t.tap(find.text('Connection help'));
    await t.pumpAndSettle();
    expect(find.text('Connect to a PC'), findsOneWidget);
  });

  testWidgets(
    'loss during presentation closes the route and blocks old callbacks',
    (t) async {
      await open(t);
      final client = sessions.single;
      client.ready.complete();
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Presentation mode'));
      await t.pumpAndSettle();
      final page = t.widget<PresentationPage>(find.byType(PresentationPage));
      client.event(LinkEvent.suspended);
      await t.pumpAndSettle();
      expect(find.byType(PresentationPage), findsNothing);
      expect(find.text('Reconnecting'), findsOneWidget);
      client.event(LinkEvent.restored);
      await t.pump();
      await expectLater(page.sendAction('next'), throwsStateError);
      page.sendLaserPosition!(100, 100);
      expect(client.commands, isEmpty);
    },
  );

  testWidgets('Air Mouse stops during loss before dismissal finishes', (
    t,
  ) async {
    const methods = MethodChannel('remotelink/air');
    const events = MethodChannel('remotelink/air/events');
    final messenger = t.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call.method);
      return call.method == 'getSensitivity' ? 1.0 : true;
    });
    messenger.setMockMethodCallHandler(events, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(events, null);
    });
    await open(t);
    final client = sessions.single;
    client.ready.complete();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Controls menu'));
    await t.pumpAndSettle();
    await t.tap(find.text('Air Mouse'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Start Air Mouse'));
    await t.pump();
    await t.tap(find.text('Start Air Mouse'));
    await t.pump();
    expect(calls, contains('start'));
    client.event(LinkEvent.suspended);
    await t.pump();
    expect(calls.last, 'stop');
    await t.pumpAndSettle();
    expect(find.text('Reconnecting'), findsOneWidget);
    expect(client.commands, isEmpty);
  });

  testWidgets('no wake packet when session is unavailable', (t) async {
    await WakeOnLan.wake('invalid', allowed: () => false);
  });

  testWidgets(
    'loss removes the screen panel and blocks late screen callbacks',
    (t) async {
      await open(t);
      final client = sessions.single;
      client.supportsScreenShare = true;
      client.ready.complete();
      await t.pumpAndSettle();
      await t.tap(find.byType(Switch).first);
      await t.pumpAndSettle();
      final preview = t.widget<DesktopPreviewPanel>(
        find.byType(DesktopPreviewPanel),
      );
      await t.tap(find.text('Request live screen'));
      await t.pump();
      expect(client.commands, ['screen']);
      expect(find.byTooltip('Stop live screen'), findsOneWidget);
      expect(preview.client.requestScreenShare(), isFalse);
      client.event(LinkEvent.suspended);
      await t.pump();
      client.screenStatus.value = 'Previous private session';
      client.event(LinkEvent.restored);
      await t.pump();
      expect(find.byType(DesktopPreviewPanel), findsNothing);
      expect(find.text('Previous private session'), findsNothing);
      expect(preview.client.requestScreenShare(), isFalse);
      expect(client.commands, ['screen']);
    },
  );

  testWidgets(
    'network loss retires controls and returning to Wi-Fi authenticates again',
    (t) async {
      await open(t);
      final client = sessions.single;
      client.ready.complete();
      await t.pumpAndSettle();
      Future<void> changeNetwork(String value) async {
        network = value;
        await t.binding.defaultBinaryMessenger.handlePlatformMessage(
          'remotelink/network',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('networkAvailable'),
          ),
          (_) {},
        );
        await t.pump(const Duration(seconds: 1));
        await t.pump();
      }

      await changeNetwork('No active network');
      expect(client.closed, isTrue);
      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.byType(Touchpad), findsNothing);
      await changeNetwork('Wi-Fi: internet not validated');
      expect(sessions, hasLength(2));
      expect(find.byType(Touchpad), findsNothing);
      sessions.last.ready.complete();
      await t.pumpAndSettle();
      expect(find.byType(Touchpad), findsOneWidget);
    },
  );

  testWidgets('rejected saved approval stays locked without auto retries', (
    t,
  ) async {
    await open(t);
    await enter(t);
    sessions.first.ready.complete();
    await t.tap(find.text('Reconnect'));
    await t.pump();
    sessions.last.ready.completeError(const HttpException('HTTP 403'));
    await t.pumpAndSettle();
    await t.pump(const Duration(minutes: 2));
    expect(find.textContaining('Approval was rejected'), findsOneWidget);
    expect(find.byType(Touchpad), findsNothing);
    expect(sessions, hasLength(2));
  });
}
