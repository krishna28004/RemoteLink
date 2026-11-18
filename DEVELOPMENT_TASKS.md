# RemoteLink development tasks

This is an ordered execution list. Evidence for completion must come from actual checks, not source presence alone.

The consumer journey has **two QR codes**: a Windows setup QR for the official Flutter APK download page, followed by a temporary pairing QR scanned inside the installed Flutter app. The current tray implements only the latter for the browser controller. See [install and pairing flow](docs/INSTALL_AND_PAIRING_FLOW.md). Do not display a download QR that points to a nonexistent APK or unofficial page.

## Phase 1 — local controller (active)

- [x] Inspect local touch → transport → parser → `SendInput` path and publish baseline.
- [x] Add a phone diagnostics panel for transport, pointer samples, queue/coalescing/drop counts, RTT and server processing duration.
- [x] Add connection-drop and WSS-startup counters; report failed click/key enqueue to the user.
- [x] Record whether a failed WSS request reached the companion HTTP pipeline; fix loss of clamped relative movement remainder. Isolated LAN and protocol regressions passed.
- [x] Capture the first real-phone diagnostics: HTTPS fallback, WSS request reached HTTP pipeline, request RTT P95 125.8 ms/max 2279.7 ms, server processing P95 7.6 ms/max 20.7 ms. Capture interval was not reported.
- [x] Require an approved browser session as well as a one-use ticket for WSS; retain the exact last WSS server rejection in Connection Details. Isolated regression passed.
- [x] Run the `tray-phase1-wss-cause` package on Android: the request reached HTTP middleware, but there was no endpoint event; WSS did not become active.
- [x] Investigate the `wss-cause` phone screenshot: request reached the HTTP pipeline, but no endpoint rejection or ready frame was recorded. The GET-only route would miss HTTP/2 WebSocket CONNECT; route GET and CONNECT and test both paths.
- [x] Validate the new route in an isolated HTTPS test: unauthorized HTTP/2 CONNECT rejected; approved session and one-use ticket received HTTP/2 `ready` and `pong` frames.
- [ ] Retest the updated route on the real Android phone; confirm WSS transport, pointer smoothness, and 60-second diagnostic distributions before closing Phase 1.
- [x] Android confirmed WebSocket transport and PC ready frame with the HTTP/2 route. User reports the pointer is a bit smoother; sustained smoothness remains open.
- [x] Separate per-connection WebSocket heartbeat RTT and send-buffer peak from HTTPS fallback timing; preserve page-lifetime connection counts.
- [ ] Run a new uninterrupted 60-second WebSocket-only trial and investigate any remaining visible stutter or unexpected disconnects.
- [ ] Run the diagnostics package on the actual Android phone for repeated 60-second sessions; record before/after transport, queue wait, RTT distribution, drops, and visible stutters.
- [ ] Identify whether WSS is blocked before the HTTP pipeline, rejected by origin/auth/upgrade, or closes after accept; fix the proven cause.
- [ ] If HTTPS POST remains active, improve movement scheduling based on captured queue/RTT results while preserving cumulative relative displacement and reliable discrete input.
- [ ] Verify mouse, both clicks, scroll, text/special keys, refresh, disconnection, companion restart and mid-session revoke on Android.
- [ ] Measure idle/active PC CPU/RAM and Android battery impact with repeatable procedure.

Phase 1 release gate: no obvious stutter in repeated real-phone trials; no silent loss of click/key actions; published median/P95/max **round-trip** results. One-way or screen-to-pointer latency requires proper clocks or external measurement.

## Phase 2 — Windows product

- [ ] Fold remote presence and room handling into the normal tray lifecycle with clear offline state.
- [x] Add a local QR display to the existing short-lived LAN pairing dialog; preserve the link fallback and PC approval.
- [ ] Verify QR scan on the real phone and complete first-use approval, device management, diagnostics, safe startup/restart/sleep behavior.
- [ ] Package an installer and uninstaller without requiring PowerShell for normal use.

## Phase 3 — Flutter Android

- [ ] Establish a build environment with enough storage; the current PC has no Flutter or Android SDK and about 8.5 GB free on C:.
- [ ] Verify maintained Flutter/Dart plugin compatibility and licenses before choosing packages.
- [ ] Build native Flutter UI and Android Keystore identity/key storage; retain PWA until equivalent end-to-end tests pass.
- [ ] Reuse existing RemoteLink pairing, input and signaling protocols; add in-app QR scan, saved PCs, connect/disconnect and core controls.
- [ ] Build and verify an Android APK, then prepare the official HTTPS download page before adding the first Windows setup QR.

## Phase 4 onward — remote reliability and release

- [ ] Deploy HTTPS/WSS signaling and coturn only after user approval; keep secrets outside Git.
- [ ] Prove real phone mobile-data and different-network input, direct and forced-relay candidate pairs.
- [ ] Recover safely across network changes, restarts and sleep; verify revocation during control.
- [ ] Measure installer/APK sizes, startup, CPU, RAM, battery, latency, relay egress and reconnection time.
- [ ] Prepare signed release packages, privacy/security docs and upgrade/uninstall flow.

No commit, push, or cloud deployment is authorized by this task.
