# RemoteLink

RemoteLink is a local Wi-Fi controller for Windows. It has a Flutter/Dart Android client prototype and an existing browser client; the development tray currently shows a temporary pairing QR. The intended consumer flow uses **two QR codes**: Windows setup links to the official Android app download, then the companion displays a temporary pairing QR after installation. See the [install and pairing flow](docs/INSTALL_AND_PAIRING_FLOW.md). The Flutter client has a debug APK, but Android Keystore identity, saved-PC reconnect, the official download page, and the Windows installer are not complete.

RemoteLink's internet mode is under development. The phone client includes an installable PWA shell on a deployed HTTPS origin, but Android APK packaging and real mobile-data verification remain. See the [WebRTC, signaling and TURN implementation](docs/REMOTE_CONNECTIVITY.md).

The local HTTPS phone controller is also installable on Android and can sign in again with a saved device key. Follow the [local Android app setup and verification guide](docs/LOCAL_ANDROID_APP.md). For a temporary no-card mobile-data experiment, see the [Cloudflare Quick Tunnel pilot](docs/CLOUDFLARE_QUICK_TUNNEL_PILOT.md); a permanent remote service is not deployed.

For a no-card mobile-data experiment, use the [temporary Cloudflare Quick Tunnel pilot](docs/CLOUDFLARE_QUICK_TUNNEL_PILOT.md). It routes public HTTPS/WSS to the loopback-only Windows controller; it is not the production signaling/presence service or a TURN deployment.

If the phone reaches the local HTTPS page but its secure WebSocket fails, the controller tries an authenticated HTTPS input fallback. The tray reports **Phone connected (HTTPS)** when it succeeds. This fallback is for the local Wi-Fi controller; real Android performance and internet control still require separate verification.

## Windows tray preview

The new tray app starts the existing companion and manages pairing without a PowerShell console. If this PC has the test PFX in `Documents/RemoteLink-LAN-Test`, the tray asks for its password once, protects that password with Windows DPAPI, and starts HTTPS. Approved phone credentials are remembered only on HTTPS. If no PFX is present, the tray uses a **local LAN preview** over unencrypted HTTP; use that mode only on a trusted private Wi-Fi network. Stop the old PowerShell companion before opening the tray app.

Build the development package once with `scripts/Build-Tray.ps1`, then double-click `artifacts/tray/Open RemoteLink.vbs`. Right-click the RemoteLink tray icon for **Open RemoteLink**, **Remote Access (preview)**, **Pair Device**, **Approved Devices**, **Disconnect**, **Resume**, **Start at sign-in**, and **Exit**. Pair Device shows a QR code for the existing two-minute **browser pairing** invitation. It is not the future setup QR for installing the Flutter app. Compare the phone's code with the Windows approval prompt and approve on the PC. The copyable link remains available. Disconnect pauses control until Resume. Approved Devices lists trusted phones and can revoke each one. A remembered browser client proves possession of a non-exportable browser private key to sign in again on HTTPS. The development launcher uses the .NET SDK path on this PC. The final installer will provide a normal shortcut and runtime setup.

The tray runs only while the Windows user is signed in. The PC must be awake for input to work. It retries a crashed companion with bounded delays. Disconnect stays paused across companion restarts until Resume. The pairing link window remains open while the tray receives and displays the phone approval request. Set **Remote Service Address** to a deployed RemoteLink HTTPS signaling service. The tray then keeps outbound authenticated PC presence and accepts fresh requests from previously approved phones without a new pairing link. **Remote Access (preview)** is still used for first approval. Remote device revocation is available under **Remote Approved Devices**. Internet use still requires a deployed HTTPS signaling service and a reachable TURN server, and has not been validated on real mobile data.

The current milestone and its acceptance criteria are in [the roadmap](docs/PRODUCT_ROADMAP.md). See [MVP scope](docs/MVP_SCOPE.md) for the supported experience.

## Run the Windows companion

Install the .NET 10 SDK, then run from the repository root:

```powershell
dotnet run --project windows-companion
Invoke-RestMethod http://127.0.0.1:5078/health
```

The foundation listens on Windows loopback and exposes a health endpoint.

```powershell
./scripts/Smoke.ps1
```

The companion serves the controller at `http://127.0.0.1:5078/`. Type `pair` at the PC console, then compare the confirmation code before approving. For a phone connection, follow the [LAN test guide](docs/LAN_TEST.md). For a quick local test, run `scripts/Start-LanTest.ps1` on a trusted private Wi-Fi network.

To run the parser and input mapping checks:

```powershell
dotnet run --project tests/ProtocolChecks
```

After building the companion, `node scripts/PairingCheck.mjs dotnet 5088 --web` checks pairing, the controller assets, and socket reconnection without sending live input.
