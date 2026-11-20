# RemoteLink video implementation report

- Windows WebView2 receiver and shared negotiation helper reserve the offered video transceiver before the answer. Share and stop change the sender source without requiring a second offer. The browser owns capture and encoding. The Windows receiver only enables sharing on an approved peer with a video slot. The default is up to 720p, 12 fps preferred, 15 fps maximum, with a best effort 1.5 Mbps sender cap.
- The tray reports the share in the session window and icon tooltip. It ends the peer on suspend in addition to lock and logoff. Stage and codec logs omit room IDs, SDP, addresses, credentials and content.
- Flutter retains early or streamless video tracks, attaches the renderer after the approved share message, waits for the first-frame callback, and provides an independent retry after capture or frame timeout. Reliable channel authorization no longer depends on the optional motion channel callback. Movement still prefers the motion channel. A bounded fallback uses the reliable channel only when discrete input is not queued. Existing Windows authorization and input validation still apply.
- Existing signaling room and ticket authentication stay in place. The repair needs both Windows and Android updates. The user can keep app data and the saved device identity. Restarting a temporary Quick Tunnel can still change its addresses and require a fresh QR.

## Files changed for this repair

- remote-signaling/webrtc.mjs
- windows-tray/RemoteWeb/receiver.mjs
- windows-tray/RemotePilotForm.cs
- windows-tray/Program.cs
- android-app/lib/core/remote_webrtc_client.dart
- android-app/lib/core/lan_client.dart
- android-app/lib/features/control/control_widgets.dart
- android-app/pubspec.yaml
- android-app/test/control_surface_test.dart
- tests/WebRtcMediaChecks.mjs

A physical phone and owner-confirmed Windows capture are required to close the remaining acceptance criteria.

The authenticated signaling relay now consumes the ICE end-of-candidates marker without aborting the room or passing an empty candidate to legacy Android receivers. Modified remote-signaling/SignalSocket.cs and added tests/WebRtcSignalingChecks.mjs. The earlier build failed the regression and the repaired service passed. The Windows receiver can report DTLS connected and direct or relayed path from transport stats when available.
The setup folder contains Android 0.2.8. Release packaging reported 36.5 MiB. The Windows launcher builds the matching tray and signaling source on the next start.
