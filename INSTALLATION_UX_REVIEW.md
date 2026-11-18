# Installation and UX Review

## Current flow

1. User starts the Windows tray package.
2. User selects **Pair Device**; Windows creates a two-minute QR invitation and shows a QR plus a copy-link fallback.
3. User installs/opens the Flutter app and scans the QR.
4. Windows owner approves the phone.
5. Android registers a P-256 identity and is intended to save the PC.
6. On a later launch, user selects the saved PC and reconnects without a new QR.
7. The connected screen offers touchpad, left/right click, two-finger scroll, text input, and supported special keys.

Steps 1–4 were covered by earlier script/PWA use and automated checks; this latest Flutter scan-and-approve flow has not been physically verified. Steps 5–7 are implemented in source, with the native runtime path awaiting a phone test.

## Friction and developer-only requirements

- The current Windows output is a folder with a VBS launcher, not an installer. The VBS contains an absolute path to the development machine’s custom .NET SDK. It will not be portable as downloaded to another Windows computer.
- The tray and companion require .NET 10 Desktop and ASP.NET Core frameworks; the current developer launcher uses a local SDK installation.
- Pairing is LAN-only and requires an awake PC, running companion, current private LAN IP, and both devices on reachable networks.
- The current TLS certificate is a private test CA. Flutter trusts the public CA supplied in the pairing QR; the Windows machine’s default certificate roots do not trust that private CA.
- Android release APK is debug-key signed. There is no official app download page, production signing key, Play Store package, or update channel.
- First pairing needs an owner approval on Windows. A phone forgotten in Android settings remains authorized on Windows until the owner revokes it there.
- The Android device list currently shows the saved origin, but online/offline presence is not integrated into this LAN app flow.
- Actual touchpad latency and visible connection state are not yet diagnosed in Flutter; the detailed diagnostics previously shown belong to the PWA.
- Ctrl/Alt/Shift modifier keys are not in the current Android control UI or Windows key whitelist; they cannot currently be tested or used.

## Consumer-experience improvements after integration validation

1. Replace the VBS/developer SDK dependency with a signed installer and managed runtime strategy.
2. Add a first-run PC name and pairing approval state that clearly distinguishes “paired,” “online,” and “connected.”
3. Provide a download/update channel and sign the Android app with a stable release key.
4. Add an explicit “Revoke on PC” explanation/action or retain clear wording that local Forget does not revoke the PC authorization.
5. Add user-safe diagnostics after native real-device tests establish which metrics are reliable.
6. Do not advertise mobile-data use until remote PC presence, session routing, STUN/TURN, and real cross-network tests are complete.
