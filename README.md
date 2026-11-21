# RemoteLink

RemoteLink lets an approved Android phone control a Windows PC. The Android client is Flutter/Dart; the Windows tray and companion are C#/.NET. Pairing requires approval on Windows.

RemoteLink is pre-release. Start with the [documentation index](docs/README.md). Developers should read [CONTRIBUTING.md](CONTRIBUTING.md); vulnerabilities should follow the private process in [SECURITY.md](SECURITY.md).

## What works today

- **Presentation mode (experimental):** previous/next slide, start/end show, and laser controls use the existing authenticated connection and Microsoft PowerPoint desktop. The repair is undergoing integration testing; an app menu alone does not prove working slide control. See [usage and validation](docs/PRESENTATION_MODE_REPAIR.md).
- The user has confirmed that the installed Flutter app controls the PC over mobile data while Windows is on Wi-Fi, using the temporary Cloudflare Quick Tunnel. Pointer movement was reported as smooth.
- Same-network HTTPS/WSS control and authenticated HTTPS fallback remain available.
- The Windows companion validates mouse and keyboard input through its approved-device session.
- The Sleep PC action is implemented in the authenticated local control path and the authenticated WebRTC receiver. The remote path still needs a real-session sleep/resume test.
- A live desktop-view request and WebRTC video receive path are implemented for RemoteLink WebRTC sessions. Windows requires an explicit local share action and the system screen/window picker. This is build-verified, not yet physically verified, and does not work over the LAN/Quick Tunnel WebSocket-only controller.
- Wake-on-LAN is disabled until a supported path is configured. Windows sign-in stays on the PC.

The mobile-data observation verifies the temporary HTTPS/WebSocket tunnel route, not direct WebRTC or TURN. The Quick Tunnel address changes when restarted and is not a permanent RemoteLink service.

## First-time mobile-data pilot

Open the `setup` folder. Install `RemoteLink Android.apk` over the current phone app, then double-click `Start RemoteLink.cmd` on Windows. Keep its window open, scan the tray's QR, and approve the phone. The short instructions are in `setup/READ ME.txt`. A first-time Windows PC needs the Cloudflare Tunnel connector and the .NET 10 SDK. This development pilot uses direct STUN-only WebRTC, with no TURN relay. Follow the [first-time setup guide](docs/FIRST_TIME_SETUP.md) for details.

For same-Wi-Fi control, Cloudflare is not needed. Start the Windows tray, select **Pair Device**, scan its QR in RemoteLink on Android, and approve the matching request on Windows.

## What a deployable product still needs

Ordinary users should install a signed Windows package and Android app, then scan and approve one QR. They should not install SDKs, use PowerShell, or create cloud accounts. RemoteLink does not yet provide that Windows installer, a stable hosted signaling service, or TURN. Those are publisher/deployment tasks; the temporary Quick Tunnel should not be presented as an always-on service.

See the [network audit](REMOTELINK_NETWORK_AUDIT.md), [test matrix](TEST_MATRIX.md), [development roadmap](NEXT_DEVELOPMENT_ROADMAP.md), [sleep/screen-share plan](docs/POWER_AND_SCREENSHARE_PLAN.md), and [screen-share/setup status](docs/SCREEN_SHARING_AND_SETUP_STATUS.md) for current limits and next work.

## Developer commands

Build the Windows tray package with the installed .NET 10 SDK:

```powershell
.\scripts\Build-Tray.ps1 -Output artifacts\tray
```

Build architecture-specific Android validation APKs from `android-app`:

```powershell
flutter build apk --release --split-per-abi
```

The current release build uses the development signing key and is not ready for public distribution. The generated APK is ignored by Git.
