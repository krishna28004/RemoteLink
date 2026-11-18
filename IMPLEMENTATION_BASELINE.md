# RemoteLink implementation baseline

17 November 2026. Baseline revision: `a5147cf` plus uncommitted Phase 1 diagnostic changes. This document records observed behavior and source paths; builds alone do not establish Android or internet operation.

| Area | Status | Evidence / current limit |
|---|---|---|
| Windows tray and local companion | Implemented and verified | `windows-tray/Program.cs` runs from `artifacts/tray-phase1-http2-wss`; companion listens on private port 5078. The newer `tray-phase1-transport-metrics` package is built but is not the running process. |
| Local mouse, clicks, scroll and keyboard | Implemented and verified | User reports same-Wi-Fi control; protocol and mapping checks passed. Pointer stutters intermittently. |
| Local trusted pairing, DPAPI and revoke | Implemented and verified | `Pairing`, `DeviceStore`, and automated checks cover challenge signing, replay, pause, revoke and session replacement. |
| Local WSS | Partially implemented | WSS endpoint and client work in loopback checks. Android WSS previously closed before the endpoint accepted it; root cause remains open. |
| Authenticated local HTTPS input | Implemented and verified | Fallback uses same authorized lease and input parser. User reports it connects. Current real phone transport has not been captured from the new diagnostics panel. |
| Android application | Prototype only | Installed client is a PWA. No Flutter project or Android APK exists. Flutter/Dart is the mandated native path after Phase 1. |
| Signaling, identity registry, presence, WebRTC | Prototype only | Code and automated checks exist. The remote WebView2 receiver connects channel messages to Windows input in source, but no actual cross-network phone input has been verified. |
| Public HTTPS/TURN infrastructure | Not implemented | Deployment templates contain placeholders; no configured public service address, signaling/TURN listener, or mobile-data result. |

## Phase 1 runtime snapshot

- The user opened `artifacts/tray-phase1-http2-wss` and confirmed WebSocket transport on Android. The newer per-connection diagnostics package has not yet been tried on Android.
- A .NET companion process listened at the laptop's private IPv4 address on port 5078.
- The phone was not attached to an established socket in one short snapshot; a snapshot cannot diagnose short connection losses.
- The earlier diagnostic package showed HTTPS fallback and intermittent request round trips over two seconds. The HTTP/2 package then established a real Android WebSocket session; the user said pointer movement felt a bit smoother. Its cumulative timing counters mixed transport sessions. The latest package separates them per connection and still needs a real-phone trial.

Previous audit: `REMOTELINK_IMPLEMENTATION_AUDIT.md`, `REMOTELINK_NETWORK_AUDIT.md`, `POINTER_LATENCY_REPORT.md`, `TEST_MATRIX.md`, `NEXT_DEVELOPMENT_ROADMAP.md`.
