# RemoteLink WebRTC Implementation Checklist

Date: 2026-11-22  
Branch: `hardening/p0-auth-revocation` (local only; not pushed)  
Base: `34ee9f1`  
Repository: `C:\Users\user\Documents\remoteLink`

Status labels:

- `[x]` implemented and verified with automated evidence.
- `[ ]` not implemented or not verified.
- `PHYSICAL` means a real Windows PC and Android device; none was attached in this pass.

## 1. Existing Architecture

- **Android:** Flutter/Dart `RemoteLinkRemoteClient`; `flutter_webrtc` creates one `RTCPeerConnection`, one recvonly video transceiver, a reliable `remotelink.v1` DataChannel, and a motion `remotelink.motion.v1` channel.
- **Signaling:** ASP.NET Core service at `remote-signaling/Program.cs`; PC/phone enrollment, presence, one-use rooms/tickets, SDP/ICE relay, TURN credential issuance, and revocation.
- **Windows host:** `windows-tray/RemotePilotForm.cs` hosts a WebView2 receiver (`RemoteWeb/receiver.mjs`), authenticates the phone, opens the input lease, and bridges control messages to `windows-companion`.
- **WebRTC host:** `remote-signaling/webrtc.mjs` is shared by the WebView2 receiver and browser controller; the Android app has its own Dart implementation.
- **Capture:** WebView2 `getDisplayMedia` in `receiver.mjs`; the selected track is attached to the pre-negotiated video transceiver with `replaceTrack`.
- **Input:** reliable channel for clicks/keys/scroll/presentation; optional motion channel for pointer updates.
- **Identity:** P-256 persistent PC/phone keys, signed enrollment challenges, DTLS fingerprint approval code, host proof, and revocation tombstones.

## 2. Root Causes Discovered

1. **Motion channel was rejected:** Android requested `maxPacketLifeTime=100`; `flutter_webrtc 1.6.3` did not map that field reliably, while the host required exactly `maxPacketLifeTime===100`. Pointer movement therefore fell back to the reliable channel.
2. **Origin handling trusted infrastructure input:** the signaling service accepted missing Origin and derived same-host trust from the request Host/forwarded headers. This was weaker than the documented model.
3. **ICE disconnection was terminal:** Android treated `Disconnected` and `Failed` the same and immediately asked the app to reconnect. There was no grace period, ICE restart, or TURN credential refresh.
4. **No bounded presence wait:** the phone could poll for a PC for 80 × 1.5 seconds (about 120 seconds) with no overall deadline.
5. **Video liveness depended only on the renderer callback:** a missed first-frame callback could hide a working stream or let the 25-second watchdog stop it.
6. **Track replacement could be ignored:** `_attachScreen` returned when `renderer.srcObject` was already set, so a replacement track could leave the old frame.
7. **Unbounded motion bursts could terminate control:** the host's 120-message/s total limit applied to optional motion, and a rate-limited motion message stopped the session.
8. **No motion sequence:** delayed or reordered motion packets could be applied after newer ones.

## 3. WebRTC Implementation Status

| Area | Status | Evidence |
|---|---|---|
| Android host proof before control | `[x]` implemented/tested | `host_proof_test.dart` (8 cases) |
| Windows phone proof before lease | `[x]` implemented/tested | `DeviceStoreChecks` signed challenge/replay |
| Authenticated offer/answer | `[x]` implemented/tested | `WebRtcSignalingChecks` |
| Trickle ICE and end-of-candidates | `[x]` implemented/tested | `WebRtcSignalingChecks` |
| Video transceiver pre-negotiation | `[x]` implemented/tested | Browser media harness |
| Reliable control channel | `[x]` implemented/tested | Browser media harness |
| Motion channel acceptance | `[x]` implemented/tested | `WebRtcDataChannelChecks` |
| Motion sequencing/stale drop | `[x]` implemented/tested | `DeviceStoreChecks` |
| ICE restart | `[x]` implemented/tested in browser harness | `WebRtcMediaChecks` |
| TURN force-relay switch | `[x]` implemented; not physically verified | `REMOTELINK_FORCE_TURN` |
| Actual Windows capture → Android frames | `[ ]` not physically verified | No device/VM |
| Cross-network / forced TURN | `[ ]` not verified | No TURN deployment |
| One-time reconnect after reboot | `[ ]` blocked | No stable public endpoint |

## 4. Authentication Verification

- `[x]` Android requires a fresh host challenge, a P-256 signature from the QR-pinned key, a matching nonce, and a fresh `ready`.
- `[x]` Unsigned, replayed, wrong-key, stale, and malformed readiness fail closed.
- `[x]` Windows verifies the phone's signed proof before creating an input lease.
- `[x]` Revocation is a durable tombstone; the host polls every 2 seconds and checks the authorization flag at the input boundary.
- `[x]` Active rooms are canceled on phone or PC revocation.
- `[ ]` Physical forged-ready and revocation-latency tests remain.

## 5. SDP Negotiation

- Deterministic strategy: **Android is the offerer; the Windows WebView2 receiver is the answerer**. The host does not create competing offers while `fixedMedia` is true.
- `[x]` Android adds a recvonly video transceiver before the offer.
- `[x]` Host reserves a sendonly sender in the first answer; capture uses `replaceTrack` later without a fragile late m-line.
- `[x]` Android buffers candidates before the remote description and drains them after it is set.
- `[x]` Android sends end-of-candidates as no empty candidate, and the signaling service accepts the Chromium marker.
- `[x]` ICE restart: Android calls `restartIce`, creates a fresh offer, and the host answers over the still-open signaling room.
- `[x]` Browser harness confirms video and control survive ICE restart.
- `[ ]` Physical Wi-Fi ↔ cellular handover remains unverified.

## 6. ICE, STUN, and TURN

- `[x]` ICE servers are fetched from the authenticated room endpoint.
- `[x]` Android can force relay with `--dart-define=REMOTELINK_FORCE_TURN=true`.
- `[x]` ICE restart refreshes `/ice` credentials before restarting.
- `[x]` TURN credentials are short-lived and the server has HMAC TURN support.
- `[ ]` No TURN server is deployed in this workspace; no relay candidate pair has been selected or measured.
- `[ ]` Forced-TURN, CGNAT, UDP/TCP/TLS relay, and 60-minute relay tests are NOT TESTED.
- `[ ]` TURN quota/bandwidth hardening remains from the audit.

## 7. DataChannels

- `[x]` `remotelink.v1`: ordered, reliable, versioned, size-validated, authorized.
- `[x]` `remotelink.motion.v1`: unordered, zero-retransmit on Android; host also accepts the browser's 100 ms lifetime form and the plugin's unordered fallback form.
- `[x]` Reliable channel is independent of motion-channel availability.
- `[x]` Motion closes do not terminate the reliable control channel.
- `[x]` Android adds a monotonic `seq`; Windows drops stale/duplicate motion without closing control.
- `[x]` Excess optional motion returns `Ignored`, not `RateLimited`/session teardown.
- `[x]` Host validates channel labels, ordering, retransmit/lifetime, and message size.
- `[ ]` Real loss/jitter pointer measurement remains.

## 8. Windows Capture

- `[ ]` Capture requires the local **Share this PC screen** button and the Windows picker — code path present; Windows picker not exercised.
- `[ ]` Capture requires an active authorized lease and is canceled if the phone is unauthorized/paused — code path present; physical test not run.
- `[ ]` Capture track is attached to the pre-negotiated sender with `replaceTrack` — code path present; Windows capture not exercised.
- `[ ]` Stop, track-ended, lock/logoff, suspend, channel close, and form teardown stop capture — code paths present; physical test not run.
- `[ ]` Video capture denial does not close the control channel — code path present; no physical denial test.
- `[ ]` Capture generation guards prevent a late picker result from attaching after stop — code path present; no physical picker test.
- `[ ]` Physical Windows picker, monitor selection, and projector/multi-monitor capture are NOT TESTED.

## 9. Flutter Video Rendering

- `[ ]` `onTrack` stores an early track even before screen-share approval — code path present; no early-track physical test.
- `[ ]` Streamless tracks create a local `MediaStream` wrapper — code path present; browser harness used a streamed track.
- `[ ]` Renderer lifecycle is guarded against close/reconnect races — code path present; no device race test.
- `[ ]` A replacement track detaches the old renderer target — code path present; browser harness covers transport replacement, not Flutter rendering.
- `[x]` `VideoLiveness` marks live only on monotonic `framesDecoded` progress; a stalled counter shows a stalled status without killing control.
- `[ ]` Video stop/denial leaves input authorized — code path present; physical test not run.
- `[x]` VideoLiveness unit tests pass.
- `[ ]` Actual Flutter first frame, five-minute playback, rotation/background, and decoder behavior on a physical device are NOT TESTED.

## 10. Reconnection and Session Lifecycle

- `[x]` Saved PC identity and auto-connect remain.
- `[x]` Route policy uses local/tunnel first where appropriate.
- `[x]` `401/403/423` are terminal; no LAN downgrade after authorization failure.
- `[x]` PC presence wait is bounded to 40 seconds.
- `[x]` ICE disconnect waits 5 seconds, attempts up to two ICE restarts, and declares interruption if recovery fails.
- `[x]` TURN credentials refresh before ICE restart.
- `[x]` Heartbeat stale-close is suspended during ICE recovery and reset on reconnect.
- `[x]` Backend/device restart creates fresh signed sessions.
- `[ ]` Real 1-hour/24-hour, reboot, mobile-data, and network-switch tests remain unverified.

## 11. Performance

No new latency or fps numbers are claimed.

- `[x]` Pointer sends are coalesced and backpressured (existing behavior).
- `[x]` Stale motion is dropped at the host.
- `[x]` Optional motion overload is degraded, not fatal.
- `[x]` Video is 1280×720 ideal, 12–15 fps, 1.5 Mbps sender cap in the current capture code.
- `[ ]` Measured pointer RTT, video first-frame time, dropped-frame rate, CPU, and battery remain NOT MEASURED.

## 12. Security Findings Addressed

- `[x]` Browser origins must match configured origins; spoofed `Origin` is rejected (401/403 path).
- `[x]` Signaling no longer trusts request Host/X-Forwarded-Host for origin admission or CSP.
- `[x]` Production can require Origin with `RemoteLink__RequireSignalOrigin=true`; native clients may omit it but still need a one-use ticket and approved/signed session.
- `[x]` Host proof and revocation checks occur before input/video.
- `[x]` No private key, token, QR secret, keystroke, or screen content is added to diagnostics.
- `[x]` Correlation IDs are added to Android diagnostics and Windows preview logs.
- `[ ]` Independent security review and physical revocation tests remain.

## 13. Tests Executed

| Command/check | Result |
|---|---|
| `flutter analyze` | **PASS** — no issues |
| `flutter test` | **PASS — 33 tests** |
| `dotnet build windows-companion` | **PASS** — 0 warnings/errors |
| `dotnet build windows-tray` | **PASS** — 0 warnings/errors |
| `dotnet build remote-signaling` | **PASS** — 0 warnings/errors |
| `ProtocolChecks` | **PASS — 31 + 5** |
| `DeviceStoreChecks` | **PASS** — includes motion sequence and burst tests |
| `RemoteRegistryChecks` | **PASS** — including revocation restart |
| `WebRtcSignalingChecks` | **PASS** — origin rejection, SDP/ICE, phone/PC revocation |
| `WebRtcMediaChecks` | **PASS** — VP8, 18 frames, control after stop, ICE restart |
| `WebRtcDataChannelChecks` | **PASS** — Android/browser motion forms |
| `PairingCheck` basic | **PASS** |
| `PairingCheck --presentation` | **PASS** |
| Android release APK build | **PASS** — 70,835,794 bytes, SHA-256 `692CC6EDDCEB5F585E48AB94F5BC70D19149B5A1C2AE74863A3DF1D7F5F0BDA4`, debug-signed |
| Android release AAB build | **PASS** — 80,000,091 bytes, SHA-256 `811515A2375E5849C96ACE9352A048DEFAE48CB8F8D610BBC41F36AC40F003FF`, debug-signed |

## 14. Physical Tests

**All NOT TESTED in this pass.**

- [ ] Same-Wi-Fi Android/Windows control.
- [ ] Android mobile data.
- [ ] Different Wi-Fi / Ethernet combinations.
- [ ] Windows reboot and auto-reconnect.
- [ ] Android reopen after 1 hour and 24 hours.
- [ ] Forced TURN relay.
- [ ] Pointer under congestion/loss.
- [ ] Mouse and keyboard during video.
- [ ] Desktop stream start/stop/restart.
- [ ] Actual moving desktop frames on the phone.
- [ ] Capture permission denied.
- [ ] Windows lock/UAC.
- [ ] Revocation during active input/video.
- [ ] Network switch during a session.

Do not mark these complete from browser or unit evidence.

## 15. Files Changed

- `android-app/lib/core/remote_webrtc_client.dart`
- `android-app/lib/core/video_liveness.dart`
- `android-app/test/video_liveness_test.dart`
- `remote-signaling/webrtc.mjs`
- `remote-signaling/Program.cs`
- `windows-companion/Input/InputCommand.cs`
- `windows-companion/ControlInputSession.cs`
- `windows-tray/RemotePilotForm.cs`
- `tests/DeviceStoreChecks/Program.cs`
- `tests/WebRtcSignalingChecks.mjs`
- `tests/WebRtcMediaChecks.mjs`
- `tests/WebRtcDataChannelChecks.mjs`
- `.github/workflows/validate.yml`

## 16. Remaining Blockers

1. No physical Windows/Android/projector verification.
2. No deployed stable signaling endpoint or TURN server.
3. No forced-relay or CGNAT evidence.
4. No measured first-frame/latency/fps/CPU/battery results.
5. No independent security review.
6. Long-session ICE restart and screen-share renegotiation need device evidence.
7. Quick Tunnel remains a development path; production input must stay on WebRTC/DTLS.
8. Existing installer/signing/privacy/legal/ops blockers from the production checklist remain.

## 17. Production Readiness

| Gate | Decision |
|---|---|
| Internal development | **GO** |
| Closed alpha | **NO-GO** |
| Private beta | **NO-GO** |
| Public beta | **NO-GO** |
| GA | **NO-GO** |

Code-level WebRTC correctness and automated coverage improved materially. Production readiness is still blocked by physical evidence, stable infrastructure, TURN validation, signing/distribution, and independent security review.
