# Windows and Android Integration Report

**Validation date:** 2026-11-17
**Source commit:** `e6a067b1d43ba374abd33ffb42ecb5a924ebd0b4`
**Local PC:** Windows, current private LAN address `192.168.1.3`.

## Current Windows package and runtime

- Tray executable: `artifacts/tray-persistent-identity-candidate/RemoteLink.Tray.exe`
- Tray launcher: `artifacts/tray-persistent-identity-candidate/Open RemoteLink.vbs`
- Companion assembly: `artifacts/tray-persistent-identity-candidate/companion/RemoteLink.Companion.dll` (the companion is launched by `dotnet.exe`; it is not a standalone `.exe` in this package).
- Required frameworks: `.NET 10 Microsoft.NETCore.App`, `Microsoft.WindowsDesktop.App`, and `Microsoft.AspNetCore.App`.
- The candidate VBS currently points to the development machine’s custom .NET SDK under `Documents\Codex\2026-11-15\wan\work\remotelink-sdk`. This is a developer package and is not portable as a consumer installer.
- The tray process and one companion process were observed running from this candidate package. The companion owned the listener on `192.168.1.3:5078`.
- The companion’s `/health` returned HTTP 200 after the test CA was explicitly trusted by the diagnostic client. The Pair Device dialog was not open during this validation, so actual QR rendering/scanning is not claimed.
- One idle-ish process snapshot: tray working set 62,361,600 bytes (about 59.4 MiB); companion working set 71,684,096 bytes (about 68.4 MiB). This excludes WebView2 child processes and is not a controlled CPU/RAM benchmark. The reported CPU fields were cumulative process time, not utilization percentages.

## Configuration and live endpoint

The tray chooses a private IPv4 interface and port 5078. The current test certificate is read from:

`%USERPROFILE%\Documents\RemoteLink-LAN-Test\remotelink-test-server.pfx`

The public CA file is `remotelink-test-ca.cer` in the same folder. The PFX password is stored in the DPAPI-protected file `%LOCALAPPDATA%\RemoteLink\certificate-password.dat`; no password or certificate private key was read into this report.

The app process is configured to serve HTTPS and WSS at `https://192.168.1.3:5078`. Its `/health` endpoint returned HTTP 200 with the ready protocol response when tested using the explicit public CA from the pairing setup. A normal Windows HTTP client that uses only the machine’s default roots rejected this private test chain with `PartialChain`; the app’s QR-scoped CA trust is therefore required. No certificate bypass was used.

The companion’s relevant API routes are:

- `POST /api/v1/pair` and `POST /api/v1/pair/status` for short-lived first pairing and approval.
- `POST /api/v1/device/register` for registering a phone key after approval.
- `POST /api/v1/device/challenge` and `POST /api/v1/device/session` for fresh signed authentication.
- `POST /api/v1/control-ticket` for a one-use WebSocket ticket.
- `WSS /ws/v1/control` for the control channel.

The QR encodes the two-minute invitation plus the public CA certificate. The private phone key is not placed in the QR. The tray source creates a 400-pixel zoomed QR image; the current QR was not opened and scanned on a physical handset during this audit.

## Windows identity and approval state

The following files exist; their contents were not read:

- `%LOCALAPPDATA%\RemoteLink\trusted-devices.dat` — DPAPI-protected approved phone store.
- `%LOCALAPPDATA%\RemoteLink\remote-pilot\pc-device-id` and `pc-identity.dpapi` — remote-pilot PC identity material.
- `%LOCALAPPDATA%\RemoteLink\certificate-password.dat` — DPAPI-protected certificate password.

The running companion loaded its Windows device store at startup. The tray’s Pair Device action and owner approval prompt are implemented, and pairing/device tests pass in automated integration checks. Actual prompt display and owner approval from the current tray were not triggered during this validation.

## Automated results

- Windows companion and tray Release builds: succeeded with 0 warnings and 0 errors.
- Input protocol: 22 cases passed; Windows input mapping: 5 checks passed.
- DPAPI/device-store suite: pass for signed challenges, replay rejection, restart, revocation, session replacement, pause/resume, authenticated HTTPS control, and duplicate-lease rejection.
- Remote registry suite: pass for registration/authentication, presence, routing, expiry, replay prevention, and revocation.
- Pairing integration: pass for health, approval, one-use invitation, origin, WebSocket heartbeat, duplicate prevention, reconnect, and revocation.
- Registry API integration: pass for PC enrollment, room creation, phone binding/login, presence, and revocation.
- Companion smoke test on port 5087: pass.

These are code/test-harness results. They do not verify a Flutter handset session or real Windows desktop control from Android.

## Physical integration status

The current Windows companion is live and its TLS health check succeeds when the test CA is explicitly trusted. ADB reports no attached Android device. First pairing, secure-storage persistence, reconnect, desktop input, and physical revocation remain not tested for the Flutter application.

## Update — 2026-11-18 remote-session integration build

- Windows tray Debug build: passed, 0 warnings / 0 errors.
- Windows companion Debug build: passed, 0 warnings / 0 errors.
- Remote signaling service Debug build: passed, 0 warnings / 0 errors.
- Registry checks: passed, including fresh PC/phone challenge authentication, replay rejection, multiple approved phones, presence expiry, connection routing, and immediate revocation.
- Device-store checks: passed, including DPAPI persistence, signed challenge/replay checks, revocation, session replacement, pause/resume, and duplicate-lease rejection.
- Input protocol checks: 22 cases and 5 Windows input mapping checks passed.
- Local `PairingCheck.mjs dotnet 5088 --web`: passed health, pairing approval, origin checks, WebSocket heartbeat, duplicate prevention, reconnect, and revocation.
- Release tray package prepared at `artifacts/tray-remote-webrtc-build` (26.8 MB); it is a developer package, not a consumer installer.
- Flutter analysis: passed; 7 Flutter tests passed; ARM64 APK built (37,967,099 bytes). Its SHA-256 is recorded in `ANDROID_DEVICE_TEST_REPORT.md`.
- Build/report cache cleanup retained only the APK and minimal Flutter package metadata; a 0.1 MB Gradle problems report remained locked by Windows.

The Flutter WebRTC route and integrated Windows receiver have not been exercised together on a physical Android phone. No public signaling endpoint or reachable TURN server is deployed. Therefore no direct or relayed mobile-data control result is claimed.
