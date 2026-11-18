# RemoteLink power controls and desktop sharing

## Product behavior

- The connected control screen keeps the existing touchpad, click, keyboard, and diagnostics functions.
- A power icon in the app bar opens a compact PC power sheet.
- Sleep requires an explicit confirmation and a narrowly authorized command to the active Windows companion.
- Wake is available only when a supported wake path has been detected and configured.
- The desktop preview appears only while a real video stream is active. The interface must never draw a fake “live” desktop.
- Windows sign-in remains on the PC. RemoteLink will not capture, store, transmit, or inject the Windows password.

## Existing integration points

- Android UI and WebRTC client: `android-app/lib/main.dart` and `android-app/lib/core/remote_webrtc_client.dart`.
- Shared phone input interface and LAN client: `android-app/lib/core/lan_client.dart`.
- Windows WebRTC receiver: `windows-tray/RemoteWeb/receiver.mjs` and `receiver.html`, hosted by `windows-tray/RemotePilotForm.cs`.
- Existing input authorization and SendInput path: `windows-companion/ControlInputSession.cs`, `Pairing.cs`, and `Input/WindowsInput.cs`.
- Control uses typed mouse/keyboard events. The local controller now includes a fixed sleep command; Wake-on-LAN, a Windows screen-capture source, and a video-track renderer are still not implemented.

## Sleep PC

1. Add a versioned `power.sleep` command to authenticated control channels. The current local WebSocket and HTTPS-fallback path implements it; the WebRTC pilot intentionally rejects it.
2. Validate it in the same session/authorization boundary as input, but dispatch it to a fixed power operation rather than `SendInput` or a shell.
3. Require a phone-side confirmation. Return an explicit accepted/rejected result before closing the input lease and suspending Windows.
4. Call the fixed Windows power API for sleep. The current phone status reports request acceptance, not proof that Windows entered sleep; observing the suspend transition remains future work.
5. On resume, restore companion presence, require an interactive unlocked desktop, then establish a fresh authenticated session.

### Current local-control implementation

The Flutter power sheet now confirms and sends a fixed `sleep` command over the authenticated local WebSocket. The Windows companion accepts it only under the existing approved session and active input lease, validates a 128-bit request ID, suppresses replayed IDs, and requires the interactive Windows input desktop. It acknowledges acceptance, closes the input lease, then calls the fixed Windows sleep API after a short delay. The HTTPS fallback uses the same authorization and closes its lease before suspension. The remote WebRTC pilot deliberately does not accept the command yet. The UI reports request acceptance, not proof that the PC entered sleep; Windows logs a later API rejection.

**Manual verification is still required** on the user's PC. Do not test while unsaved work is open. After the PC resumes, the phone must reconnect to the saved PC; Windows sign-in stays local.

Only an awake, running Windows companion can receive a sleep request. Closing the laptop lid, power policy, battery conditions, connected standby, and group policy can change what “sleep” does, so the actual machine must be checked.

## Wake PC

Wake-on-LAN depends on the actual machine: firmware, network adapter, driver settings, supported sleep state, power source, and router behavior all matter. The Windows setup flow should report detectable capabilities and leave Wake disabled until setup is confirmed.

- On the same LAN, a phone may send a Wake-on-LAN magic packet if Android networking and the LAN allow broadcast traffic.
- From mobile data, a phone cannot send a packet directly to a private LAN broadcast address. The cloud signaling service also cannot reach that private broadcast by itself.
- Remote wake therefore needs a supported router wake feature or a trusted always-on relay inside the home network. The PC itself cannot host that relay while asleep.
- Never expose an unauthenticated public UDP wake port. Remote wake must use authenticated, replay-protected requests and a narrowly scoped relay.

No universal laptop wake guarantee is possible. The current interface shows Wake as unavailable until a real path is configured.

## Windows sign-in boundary

RemoteLink must not send the Windows password over the ordinary keyboard channel. The current input pipeline checks for the interactive default desktop and terminates control when the session locks. Preserve this behavior. After wake, show “PC awake; sign in on the PC to resume” until Windows is unlocked. Do not stream or inject into the secure sign-in desktop.

Microsoft documents `SendInput` as input injection into the input stream, while Windows desktops isolate secure logon/UAC surfaces. Any supported phone sign-in flow would be a separate product/security review; it is not part of these features.

## Desktop sharing

Use the existing authenticated peer connection and add a video track; do not create a second unauthenticated streaming socket.

1. Windows obtains an owner-approved capture source through the supported WebView2 Screen Capture API or a native Windows Graphics Capture integration. A small proof of concept must establish which fits the current WebView2 receiver with the least new native code.
2. Start capture only after an authorized session and explicit local screen-share permission. Stop on disconnect, revocation, session lock, user stop, or suspend.
3. Send the desktop as a WebRTC video track and render it with `flutter_webrtc` in Flutter. Keep the data channels for pointer/click/keyboard commands.
4. Begin with conservative adaptive resolution/frame rate, then measure CPU, battery, bandwidth, and input latency on actual devices before tuning. The video view must not rebuild the touchpad on every frame.
5. Keep screen capture off by default, show an active sharing indicator on Windows and Android, and provide a one-tap stop control. Never record or persist frames.

The lock screen, secure desktop, and other users’ sessions are out of scope. The initial implementation should support the owner’s unlocked interactive desktop only.

## UI milestone implemented

The connected Flutter screen now follows the generated concept at `docs/design/RemoteLink-power-and-screen-share-mockup.png`: desktop preview area, touchpad, compact click/keyboard actions, and a corner power menu. The preview honestly reports that no stream is connected. Sleep is enabled for the authenticated local controller; Wake remains unavailable until a supported wake path is configured. Existing controls remain in place.

## Next implementation sequence

1. Manually verify sleep and reconnect on the user’s actual PC; same-Wi-Fi and temporary mobile-data tunnel control remain the known baseline.
2. Add Windows wake capability diagnostics and test local Wake-on-LAN on the actual PC. Design the optional home wake relay only if the hardware supports it.
3. Prototype WebView2/native desktop capture with owner consent, then carry one authenticated video track to Flutter.
4. Test lock/resume, revocation, connection loss, phone rotation/backgrounding, and resource usage on physical devices.

UI code is not evidence that sleep, wake, screen streaming, or password entry works. The latter is intentionally excluded. The new sleep action still requires a physical PC/phone test; screen streaming and Wake remain unavailable.

## Platform references

- [Microsoft `SendInput`](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput)
- [Microsoft desktop isolation](https://learn.microsoft.com/en-us/windows/win32/winstation/desktops)
- [Microsoft WebView2 screen-capture event](https://learn.microsoft.com/en-us/dotnet/api/microsoft.web.webview2.core.corewebview2.screencapturestarting)
- [Microsoft Windows system power states](https://learn.microsoft.com/en-us/windows/win32/power/system-power-states)
