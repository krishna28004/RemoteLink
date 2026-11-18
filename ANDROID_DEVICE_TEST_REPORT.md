# Android Device Test Report

**Validation date:** 2026-11-17
**Source commit:** `e6a067b1d43ba374abd33ffb42ecb5a924ebd0b4`
**Physical Android device:** Not attached to ADB; handset acceptance tests are not run.

## Build inspected

| Item | Result |
|---|---|
| Flutter project | `android-app/` |
| Package ID | `io.github.krishna28004.remotelink_android` |
| Source version | `0.2.0+2` |
| ARM64 release APK | `android-app/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` |
| Packaged candidate | `artifacts/android-persistent-identity-candidate/RemoteLink-Android-arm64.apk` |
| ARM64 APK size | 25,318,441 bytes (about 24.1 MiB) |
| Android minimum SDK | 24 |
| Existing debug APK | `android-app/build/app/outputs/flutter-apk/app-debug.apk`, version `0.1.0+1`, 201,298,141 bytes; stale relative to commit `e6a067b` |
| Signing | Release build is development/debug-key signed. Its signer matches the existing local debug APK, enabling an in-place update from that APK. Not a public release signature. |

The release APK metadata and APK Signature Scheme v2 were verified with Android build tools. The current source tree has no Android-source changes after `e6a067b`; the release artifact is version `0.2.0+2`.

## Test results

| Test | Status | Evidence |
|---|---|---|
| Flutter static analysis | PASSED — automated test only | `flutter analyze`: no issues found. |
| Flutter unit tests | PASSED — automated test only | 5 tests passed, including pairing-link parsing and P-256 identity/signature shape. |
| P-256 Android-code to .NET verifier compatibility | PASSED — automated test only | A Dart-created public key/signature was verified using .NET `ECDsa.VerifyData`. |
| APK build and signature | PASSED — automated test only | ARM64 release build succeeded and APK signature verified. |
| APK install on a handset | NOT TESTED | `adb devices -l` returned no attached devices. |
| QR scan and first approval from Flutter | NOT TESTED | Requires the handset camera and current Windows QR. |
| Android secure storage across force-stop/reopen | NOT TESTED | No handset was available. |
| Saved-PC reconnect after app restart | NOT TESTED | No handset was available. |
| Real mouse, clicks, scrolling, and keyboard | NOT TESTED in the Flutter app | Earlier successful control was through the LAN browser/PWA; it does not validate this Flutter build. |
| Revocation from the Flutter handset | NOT TESTED physically | Windows and registry revocation paths pass automated checks. |

## Control inventory from source

| Control | Source implementation | Physical Flutter status |
|---|---|---|
| Relative mouse movement and touchpad tap-to-left-click | Implemented | NOT TESTED |
| Left/right buttons and repeated clicks | Implemented | NOT TESTED |
| Two-finger vertical/horizontal scroll messages | Implemented | NOT TESTED |
| Text, Enter, Backspace, Escape, Tab | Implemented | NOT TESTED |
| Delete, arrows, Home/End, PageUp/PageDown, F1–F12 | Implemented and accepted by Windows input validator | NOT TESTED |
| Ctrl/Alt/Shift modifiers or modifier combinations | NOT IMPLEMENTED in the current Android input protocol and Windows key whitelist | NOT AVAILABLE to test |

Windows input remains restricted to the existing mouse/text/special-key parser; this report found no arbitrary command execution input.

## Handset validation steps

Keep the PC awake and on the same Wi-Fi as the phone for this LAN test. Do not uninstall or clear data from the currently installed app.

1. On Windows, use the already-running RemoteLink tray icon and choose **Pair Device**. Confirm the complete QR is visible and keep the dialog open.
2. Install the ARM64 APK over the existing app. With USB debugging enabled and the phone authorized, the exact command is:

   ```powershell
   & "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" devices -l
   & "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" install -r "C:\Users\user\Documents\remoteLink\artifacts\android-persistent-identity-candidate\RemoteLink-Android-arm64.apk"
   ```

   If ADB is unavailable, transfer that same APK to the phone and open it to update RemoteLink. Android may ask permission to install from that file source.
3. Open RemoteLink, scan the Windows QR, compare the short approval code, and approve it using the Windows tray prompt.
4. Confirm the PC appears under **My PCs**. Move the pointer, left/right click, two-finger scroll, send text, and try the displayed special keys.
5. Disconnect, force-stop and reopen the Android app, then select the saved PC. A new QR or Windows approval should not be required.
6. From Windows, revoke this phone, then verify that selecting the saved PC is rejected. The Android app should remove the locally saved entry after an authorization rejection.

Do not clear Android app data before step 5. Save screenshots of the Android status and Windows Connection Details if a step fails. Do not send pairing links, QR images, device secrets, or private-key material.

**Scope limit at the 17 November audit:** the saved PC stores a LAN origin. The separate Cloudflare tunnel workflow below is a temporary remote-access bridge, not remote discovery through RemoteLink's signaling/WebRTC service.

## Update — 2026-11-18 remote WebRTC development build

The statement above describes the earlier `0.2.0+2` audit build. The current source is `0.2.1+3` and adds a Flutter WebRTC saved-PC session client using the existing RemoteLink phone challenge, presence/request mailbox, room signaling, ICE configuration, peer proof, and ordered/reduced-reliability DataChannels. The tray now includes public PC identity metadata in the pairing QR when a trusted HTTPS RemoteLink service origin is configured; the Android app persists that metadata and retains a LAN fallback.

Current ARM64 development artifact: `artifacts/android-remote-webrtc-dev/RemoteLink-0.2.1+3-arm64-not-device-validated.apk` — 37,967,099 bytes; SHA-256 `3F7F5D1C36D2507ED8963E44853D8484087B7D01094E373F08B9ACCE43786D07`. It is development/debug-key signed, not a public release signature. The remote flow has **not** been physically tested. No public HTTPS signaling endpoint or reachable TURN service is deployed, so do not treat this build as a confirmed mobile-data release.

Updated automated results at that time: Flutter analysis passed with no issues; 7 Flutter tests passed; ARM64 release build succeeded. The separate WebRTC route was not verified by the control observation below.

## User-reported update — 2026-11-19

The user subsequently confirmed the installed Flutter app controlled the Windows PC smoothly with the phone on mobile data and the PC on Wi-Fi, using the temporary Cloudflare Quick Tunnel. This is a user-observed end-to-end tunnel result; it does not validate the separate Flutter WebRTC route, TURN, or unobserved network/resource metrics. ADB still reports no device attached to this development computer.

The current source also adds an explicitly confirmed Sleep PC command on the authenticated local WSS/HTTPS-fallback path. Windows and Android builds succeeded, but sleep and resume have not been tested on the user's hardware. Current arm64 release-optimized validation APK: `android-app/build/app/outputs/flutter-apk/app-release.apk` (67.4 MB; debug-key signed, not a distributable release). The APK is ignored by Git.
