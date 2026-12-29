import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'lan_client.dart';

/// A UI may outlive its route during dismissal, or ICE can recover between
/// two frames. Retired controls must never start sending on that link again.
final class ActiveControls
    with PointerTiming
    implements
        DragInputCapability,
        RecenterCapability,
        DesktopControl,
        ScreenRequestState {
  ActiveControls(this._link);
  final RemoteLinkInputClient _link;
  bool belongsTo(RemoteLinkInputClient? client) => identical(_link, client);
  final _ended = ValueNotifier<bool>(false);
  ValueListenable<bool> get ended => _ended;
  void retire() => _ended.value = true;

  @override
  bool get connected => !_ended.value && _link.connected;
  @override
  bool send(String type, [Map<String, Object?> fields = const {}]) =>
      connected && _link.send(type, fields);
  @override
  Future<bool> sendPresentation(String action) async =>
      connected && await _link.sendPresentation(action) && connected;
  @override
  void sendLaserPosition(int x, int y) {
    if (connected) _link.sendLaserPosition(x, y);
  }

  @override
  bool get supportsSleep => connected && _link.supportsSleep;
  @override
  Future<bool> requestSleep() async =>
      supportsSleep && await _link.requestSleep() && connected;
  @override
  bool get supportsDrag =>
      connected && _link is DragInputCapability && _link.supportsDrag;
  @override
  bool get supportsRecenter =>
      connected &&
      _link is RecenterCapability &&
      (_link as RecenterCapability).supportsRecenter;
  @override
  bool get supportsScreenShare => connected && _link.supportsScreenShare;
  @override
  bool get screenRequested =>
      connected &&
      _link is ScreenRequestState &&
      (_link as ScreenRequestState).screenRequested;
  @override
  bool requestScreenShare() =>
      supportsScreenShare && !screenRequested && _link.requestScreenShare();
  @override
  bool stopScreenShare() => supportsScreenShare && _link.stopScreenShare();
  @override
  RTCVideoRenderer? get screenRenderer =>
      connected ? _link.screenRenderer : null;
  @override
  ValueListenable<bool> get screenShareActive => _link.screenShareActive;
  @override
  ValueListenable<String> get screenStatus => _link.screenStatus;
  @override
  ValueListenable<bool> get presentationLaser => _link.presentationLaser;
  DesktopControl? get _desktop =>
      _link is DesktopControl ? _link as DesktopControl : null;
  @override
  bool get canTouchDesktop => connected && _desktop?.canTouchDesktop == true;
  @override
  String get desktopHint => _desktop?.desktopHint ?? 'View only';
  @override
  bool requestEntireDesktop() =>
      supportsScreenShare && _desktop?.requestEntireDesktop() == true;
  @override
  ValueListenable<(double, double)?> get desktopCursor =>
      _desktop?.desktopCursor ?? _emptyCursor;
  static final _emptyCursor = ValueNotifier<(double, double)?>(null);

  @override
  Map<String, Object?> get diagnostics =>
      connected ? _link.diagnostics : const {};
  PointerTiming? get _timing =>
      _link is PointerTiming ? _link as PointerTiming : null;
  @override
  double? get lastRtt => _timing?.lastRtt;
  @override
  int? get pendingPingMs => _timing?.pendingPingMs;
  @override
  void recordFrameDelay(double delayMs) => _link.recordFrameDelay(delayMs);
  @override
  void recordPointerSample() => _link.recordPointerSample();
  @override
  void recordPointerFrame({required int coalesced, required bool sent}) =>
      _link.recordPointerFrame(coalesced: coalesced, sent: sent);
  @override
  Future<void> close() async => retire();
}
