# RemoteLink install and pairing flow

This is the intended consumer experience. It has **two distinct QR codes**.

## 1. Install the Android app

Windows setup displays a QR code for the official RemoteLink Android download page. This QR is stable, contains no pairing secret, and must be shown only after a real Flutter APK and official HTTPS download page exist. A normal link is also provided for accessibility. The page must identify the publisher and APK version; release signing and upgrade behavior must be verified before public distribution.

## 2. Pair this phone with this PC

After the Flutter app is installed, the Windows companion displays a second, short-lived QR code. The Flutter app scans it and sends a pairing request. The PC shows a matching short code and requires explicit owner approval. The QR contains only the temporary invitation, never a permanent device credential. The approved phone stores its private identity in Android Keystore and remembers the PC; Windows stores the approved public identity under DPAPI.

## 3. Reconnect later

The Android app shows saved PCs. The user selects one and connects through fresh authentication and session credentials. No new QR or approval is required for an already trusted phone. The PC must be awake and RemoteLink must be running. Cross-network operation additionally requires deployed RemoteLink HTTPS signaling and TURN, followed by real mobile-data testing.

## Current implementation

| Step | Status |
|---|---|
| Windows installer and first-run setup | Not implemented |
| First QR to official Android download page | Not implemented; no official page or APK exists |
| Native Flutter Android app | Initial Flutter/Dart client is implemented: QR scan, secure invitation validation matching the Windows 48-character token, QR-bound public CA trust for the local PC, approval polling, WSS control, mouse, clicks, two-finger scroll, and basic keyboard. Static analysis and four pairing-link unit tests pass; an optimized release-mode test APK builds. ARM64 package is 22.8 MiB and universal package is 62.0 MiB. Both use the development signing key and are not public release builds. |
| Second QR for a temporary pairing invitation | Implemented in the development tray for the existing browser client; phone scan not yet verified |
| Owner approval and trusted local browser identity | Implemented and locally tested with the PWA |
| Saved-PC picker and connect button in Flutter | Not implemented; the current native client still starts from a fresh pairing invitation. |
| Cross-network mobile-data control | Not verified; public signaling and TURN are not deployed |

## Build order from here

1. Build and verify the Flutter Android client against the working local Windows controller, preserving the PWA until equivalent tests pass.
2. Add in-app QR scanning, Android Keystore identity, saved PCs, and one-tap local reconnect using the existing pairing and input protocols.
3. Produce a signed or clearly labeled test APK, a trustworthy HTTPS download page, and versioned release links.
4. Add the **first** download QR to Windows setup. Keep the **second** pairing QR in the companion, then validate the complete two-QR journey on a real phone.
5. Finish installer, remote presence, WebRTC/TURN deployment, and cross-network verification without changing the one-time pairing contract.

The Flutter and Android SDKs are installed locally on the development PC. The command-line SDK licenses have been accepted. This does not change the Flutter requirement or justify replacing it with a WebView app.
