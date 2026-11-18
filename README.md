# RemoteLink

RemoteLink lets an approved Android phone control a Windows PC. The Android client is Flutter/Dart; the Windows tray and companion are C#/.NET. Pairing requires approval on Windows.

## What works today

- The user has confirmed that the installed Flutter app controls the PC over mobile data while Windows is on Wi-Fi, using the temporary Cloudflare Quick Tunnel. Pointer movement was reported as smooth.
- Same-network HTTPS/WSS control and authenticated HTTPS fallback remain available.
- The Windows companion validates mouse and keyboard input through its approved-device session.
- The Sleep PC action is implemented in the authenticated local control path and the authenticated WebRTC receiver. The remote path still needs a real-session sleep/resume test.
- A live desktop-view request and WebRTC video receive path are implemented for RemoteLink WebRTC sessions. Windows requires an explicit local share action and the system screen/window picker. This is build-verified, not yet physically verified, and does not work over the LAN/Quick Tunnel WebSocket-only controller.
- Wake-on-LAN is disabled until a supported path is configured. Windows sign-in stays on the PC.

The mobile-data observation verifies the temporary HTTPS/WebSocket tunnel route, not direct WebRTC or TURN. The Quick Tunnel address changes when restarted and is not a permanent RemoteLink service.

## First-time mobile-data pilot

This is currently a development setup, not a consumer installer. A first-time Windows PC needs the Cloudflare Tunnel connector and the .NET 10 SDK. To avoid changing folders or typing script paths, open the repository folder and double-click `scripts/Start-RemoteLinkPilot.cmd`. It checks the prerequisites, builds the tray package, and starts the temporary tunnel. Follow the [first-time setup guide](docs/FIRST_TIME_SETUP.md) and [pilot guide](docs/CLOUDFLARE_QUICK_TUNNEL_PILOT.md).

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
