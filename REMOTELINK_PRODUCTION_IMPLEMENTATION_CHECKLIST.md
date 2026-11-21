# RemoteLink Production Implementation Checklist

Date: 2026-11-22  
Branch: `hardening/p0-auth-revocation` (local only; not pushed)  
Base revision: `04e7c24` (`fix(windows): use managed LAN certificates in normal tray startup`)  
Repository: `C:\Users\user\Documents\remoteLink`

Status legend:

- `[x]` IMPLEMENTED
- `[x]` TESTED (automated)
- `[ ]` PHYSICALLY VERIFIED
- `[~]` PARTIAL
- `[ ]` BLOCKED
- `[ ]` NOT STARTED

A checkbox does not imply every verification level. Each task states its actual level.

## 1. Executive Summary

The first implementation pass closed the two P0 security defects, fixed the failing presentation E2E check, wired the route policy, and stopped auth-failure downgrade to LAN.

Implemented and automatically tested:

- Mandatory authenticated Windows readiness for remote WebRTC.
- Durable revocation tombstones, active-room/socket cancellation, host-side 2-second enforcement polling, and fail-closed 30-second network policy.
- Router policy: local/tunnel route may be tried first; 401/403/423 is terminal on every route.
- `PairingCheck --presentation` now passes against the production `present`/`present-result` protocol.
- Laser on/off is idempotent in the native presentation path; aiming is rejected while the laser is off; native actions update the acknowledgement state.
- Presentation page resolves the current client per command instead of holding stale method tear-offs.
- Android release signing can consume a protected `android/key.properties`; an AAB build path exists and still warns when debug-signed.

Still blocked:

- Stable public signaling/TURN deployment (no domain/credentials/infrastructure approval).
- Windows installer and code signing (no certificate/tooling approval).
- Android upload key/Play App Signing/Play Console access.
- Privacy/legal approval, license decision, license notices, monitoring, backups.
- All physical-device tests.

## 2. Original Audit Findings

| # | Original finding | Status | Evidence |
|---:|---|---|---|
| 1 | One-time setup after reboot without re-pairing | `[ ] BLOCKED` | Route/reconnect improved; no stable endpoint. |
| 2 | Signed Windows installer missing | `[ ] NOT STARTED` | No certificate/tooling; no installer project yet. |
| 3 | Android AAB and Play signing missing | `[~] PARTIAL` | `key.properties` release config + `Build-Android.ps1 -Bundle`; no upload key/Play access. |
| 4 | Software updates and rollback missing | `[ ] NOT STARTED` | Requires installer/Play channel and signing. |
| 5 | Stable signaling/TURN not deployed | `[ ] BLOCKED` | Local protocol works; no domain/cloud/TURN credentials. |
| 6 | Authoritative revocation | `[x] IMPLEMENTED + TESTED` | Tombstones, room cancel, host polling, 30-s fail-closed. |
| 7 | Unsigned `ready` host-proof bypass | `[x] IMPLEMENTED + TESTED` | `HostProofGate`/`HostProofVerifier`; 8 tests. |
| 8 | `PairingCheck --presentation` fails | `[x] IMPLEMENTED + TESTED` | Command passes after protocol/capability repair. |
| 9 | Privacy/license/support/SBOM/monitoring/backups | `[~] PARTIAL` | Privacy/support drafts and SBOM generation; license/notices/monitoring/backups pending. |
| 10 | Physical Android/projector/reboot/TURN tests | `[ ] NOT EXECUTED` | No device/infrastructure available. |

## 3. Current Implementation Status

| Area | Status | Notes |
|---|---|---|
| Remote host proof | IMPLEMENTED + TESTED | Fails closed on bare/old/mismatched `ready`. |
| Revocation | IMPLEMENTED + TESTED | Automated registry and active-room tests pass; physical pending. |
| Route policy | IMPLEMENTED + TESTED | `connectionRoutes` now drives `_connectTrusted`; 401/403/423 terminal. |
| Presentation E2E | IMPLEMENTED + TESTED | `PairingCheck --presentation` passes. |
| Presentation state/laser | IMPLEMENTED + TESTED (component) | Idempotent native on, aiming gated, ack state updated. |
| Android release signing path | PARTIAL | Env/properties path; no key. |
| Stable service/TURN | NOT STARTED/BLOCKED | Config exists; deployment not authorized. |
| Windows installer | NOT STARTED/BLOCKED | Needs signing certificate and installer tooling. |
| Updates/rollback | NOT STARTED | Depends on installer/Play. |
| Privacy/license/SBOM | PARTIAL | Privacy and support drafts plus SBOM generation; license decision/notices pending. |
| Monitoring/backups | NOT STARTED | No deployment. |
| Physical acceptance | NOT EXECUTED | Manual checklist required. |

## 4. P0 Security Repairs

### 4.1 Mandatory host proof

- [x] **IMPLEMENTED** — `android-app/lib/core/host_proof.dart`.
- [x] **IMPLEMENTED** — `remote_webrtc_client.dart` accepts `ready` only after a valid pinned-host signature and matching nonce.
- [x] **IMPLEMENTED** — `RemotePilotForm.cs` sends the verified nonce in `ready`.
- [x] **TESTED** — `host_proof_test.dart`: unsigned ready, wrong key, expired challenge, replay, wrong nonce, malformed key/signature, stale verification, valid signature.
- [ ] **PHYSICALLY VERIFIED** — no Android device attached.
- Files: `android-app/lib/core/host_proof.dart`, `android-app/lib/core/remote_webrtc_client.dart`, `windows-tray/RemotePilotForm.cs`, `android-app/test/host_proof_test.dart`.
- Remaining: physical forged-ready test and old-host mixed-version test.

### 4.2 Authoritative revocation

- [x] **IMPLEMENTED** — persisted `RevokedPhones` tombstones in `DeviceRegistry`.
- [x] **IMPLEMENTED** — `AuthorizePhone` returns `409` for a tombstoned identity; sync cannot re-add it.
- [x] **IMPLEMENTED** — `GET /v1/devices/pc/{pcId}/revocations`.
- [x] **IMPLEMENTED** — `RoomTable.RevokePhone` cancels matching rooms/sockets.
- [x] **IMPLEMENTED** — operator PC revocation (`DELETE /v1/devices/pc/{pcId}` with the provisioning secret) marks the PC record revoked, clears bindings/sessions, cancels rooms, and rejects re-enrollment.
- [x] **IMPLEMENTED** — `RemoteInbox` removes tombstoned phones from both local stores.
- [x] **IMPLEMENTED** — `RemotePilotForm` polls every 2 seconds and checks `authorizationValid` at the input boundary.
- [x] **IMPLEMENTED** — 30-second fail-closed network policy.
- [x] **TESTED** — `RemoteRegistryChecks`: idempotent revoke, re-add rejection, tombstone visibility, restart persistence, 1 h/24 h.
- [x] **TESTED** — `WebRtcSignalingChecks`: revoke closes host+phone sockets, room returns 404, phone token cannot reconnect, operator PC revocation rejects re-enrollment.
- [ ] **PHYSICALLY VERIFIED** — pointer/keyboard/streaming revoke on a real device.
- Files: `remote-signaling/DeviceRegistry.cs`, `remote-signaling/Program.cs`, `remote-signaling/ConnectionMailbox.cs`, `windows-tray/RemoteInbox.cs`, `windows-tray/RemotePilotForm.cs`, `tests/RemoteRegistryChecks/Program.cs`, `tests/WebRtcSignalingChecks.mjs`, `docs/security/P0_AUTH_AND_REVOCATION.md`.
- Remaining: revocation audit log/admin console, physical latency measurement.

### 4.3 No auth-failure downgrade

- [x] **IMPLEMENTED** — `stopConnectionFallback` treats 401/403/423 as terminal.
- [x] **IMPLEMENTED** — `_connectTrusted` loops the documented routes and never tries LAN after an auth failure.
- [x] **TESTED** — `connection_policy_test.dart` covers local/remote 401, 403, 423, and a network error.
- [ ] **PHYSICALLY VERIFIED**.
- Remaining: end-to-end revoked-phone test with both remote and LAN identities.

## 5. One-Time Pairing and Reconnect

- [x] **IMPLEMENTED** — saved-PC auto-connect remains in `main.dart`.
- [x] **IMPLEMENTED** — local/tunnel-first route selection uses `connectionRoutes`.
- [x] **IMPLEMENTED** — finite jittered retry, generation guards, foreground resume.
- [x] **IMPLEMENTED** — 12-second stale-response gate and bounded close.
- [x] **PARTIAL** — Windows managed LAN certificate startup (already present at base `04e7c24`).
- [ ] **BLOCKED** — stable public signaling endpoint. No domain, DNS, TLS, or hosting approval.
- [ ] **BLOCKED** — routine reconnect without a new QR after a tunnel/address change.
- [ ] **NOT TESTED** — Windows reboot, Android process restart, 1 h/24 h real elapsed reconnect.
- Files: `android-app/lib/main.dart`, `android-app/lib/core/connection_policy.dart`.
- Remaining: named/stable endpoint, physical reboot matrix, session-resume/ICE-restart work.

## 6. Presentation Mode Repair

- [x] **IMPLEMENTED** — `PairingCheck --presentation` uses `present`/`present-result`.
- [x] **IMPLEMENTED** — ready frame advertises `presentation`, `presentationLaser`, `screenShare`, `sleep`.
- [x] **IMPLEMENTED** — `receiver.mjs` accepts capability-bearing ready frames.
- [x] **IMPLEMENTED** — dynamic client resolution in `PresentationPage`; reconnect no longer leaves stale tear-offs.
- [x] **IMPLEMENTED** — native laser-on is idempotent; aiming is rejected while off; native actions update the acknowledgement state.
- [x] **TESTED** — `PairingCheck --presentation` passes.
- [x] **TESTED** — `DeviceStoreChecks` presentation mapping/duplicate prevention.
- [x] **TESTED** — 2 Flutter presentation page tests.
- [ ] **PHYSICALLY VERIFIED** — Android + projector + PowerPoint laser/DPI/multi-monitor.
- Files: `scripts/PairingCheck.mjs`, `windows-companion/ControlChannel.cs`, `windows-companion/Input/PresentationController.cs`, `windows-companion/Input/PresentationInput.cs`, `windows-tray/RemoteWeb/receiver.mjs`, `android-app/lib/main.dart`.
- Remaining: physical projector test, DPI/letterbox mapping, COM worker serialization, wake lock.

## 7. Stable Signaling and TURN

- [x] **EXISTS** — signaling protocol, registry, presence, rooms, one-use tickets, WebRTC signaling.
- [x] **EXISTS** — short-lived TURN HMAC credential code and config example.
- [ ] **NOT STARTED** — stable DNS/TLS/reverse proxy.
- [ ] **NOT STARTED** — deployed TURN (UDP/TCP/TLS), quotas, bandwidth metrics.
- [ ] **BLOCKED** — requires owner domain/cloud/TURN approval.
- [ ] **NOT TESTED** — forced relay, CGNAT, mobile data, 60-minute relay.
- Remaining: deploy a named service and coturn; do not claim deployment until verified.

## 8. Windows Installer

- [ ] **NOT STARTED** — no MSIX/WiX/Inno project.
- [ ] **BLOCKED** — no code-signing certificate; Inno/WiX tooling not installed.
- [ ] **NOT TESTED** — clean Windows install/repair/upgrade/uninstall.
- Current state: folder publish + VBS launcher; unsigned binaries.
- Remaining: choose installer technology, add runtime/WebView2 bootstrap, sign, test on clean VM.

## 9. Android Release Packaging

- [x] **IMPLEMENTED** — `build.gradle.kts` reads `android/key.properties` and creates a release signing config when present.
- [x] **IMPLEMENTED** — `.gitignore` excludes `**/key.properties`; example file added.
- [x] **IMPLEMENTED** — `scripts/Build-Android.ps1 -Bundle` builds/copies an AAB.
- [x] **IMPLEMENTED** — script warns when output is debug-signed.
- [ ] **BLOCKED** — no upload keystore, Play App Signing, Play Console access.
- [ ] **NOT TESTED** — signed AAB build (no upload key). An unsigned/debug-signed AAB build was exercised successfully.
- Remaining: create upload key in protected storage, build signed AAB, Play internal track, versionCode migration.

## 10. Signing and Updates

- [ ] **NOT STARTED** — Windows Authenticode.
- [ ] **NOT STARTED** — Android upload key/Play signing.
- [ ] **NOT STARTED** — Windows update/rollback.
- [ ] **NOT STARTED** — Play staged rollout/forward-fix policy.
- Blocked by certificates, Play access, and installer choice.

## 11. Privacy and Licensing

- [x] **DRAFTED** — `docs/PRIVACY_DRAFT.md` describes current storage/transmission and unresolved policy decisions.
- [x] **DRAFTED** — `docs/SUPPORT.md` covers install, pairing, reconnect, streaming, presentation, troubleshooting, security reporting, and known limitations.
- [ ] **NOT APPROVED** — legal review and final hosting/subprocessor details.
- [ ] **DECISION REQUIRED** — project license. No license was added, because choosing one grants distribution rights.
- [ ] **NOT STARTED** — public support page/FAQ/security contact.
- [ ] **NOT STARTED** — in-app privacy link.

## 12. SBOM and Dependencies

- [x] **IMPLEMENTED** — `scripts/Generate-Sbom.ps1` emits CycloneDX 1.5 from .NET and Flutter dependency graphs.
- [x] **TESTED** — generated `artifacts/sbom/remotelink.cdx.json` with 77 components locally.
- [x] **IMPLEMENTED** — CI Windows job generates and uploads the SBOM artifact.
- [ ] **NOT STARTED** — license inventory/notices.
- [ ] **NOT STARTED** — dependency-review/CodeQL.
- Existing: Dependabot branches and `dotnet list package --vulnerable` currently reports no vulnerable packages.

## 13. Monitoring and Backups

- [ ] **NOT STARTED** — metrics/tracing/dashboards/alerts.
- [ ] **NOT STARTED** — encrypted registry backups and restore drill.
- [ ] **NOT STARTED** — incident-response/on-call/status page.
- [ ] **NOT STARTED** — secret manager/rotation.
- Blocked by deployment and infrastructure approval.

## 14. Automated Test Results

Executed on 2026-11-22 after the changes:

| Check | Result |
|---|---|
| `flutter analyze` | **PASS** — no issues |
| `flutter test` | **PASS** - 33 tests (was 21) |
| Windows companion Release build | **PASS** — 0 warnings/errors |
| Windows tray Release build | **PASS** — 0 warnings/errors |
| Signaling Release build | **PASS** — 0 warnings/errors |
| `ProtocolChecks` | **PASS** — 31 + 5 |
| `DeviceStoreChecks` | **PASS** |
| `RemoteRegistryChecks` | **PASS** — includes new tombstone/revocation tests |
| `PresentationChecks` build | **PASS** (not run; opens PowerPoint) |
| `WebRtcSignalingChecks` | **PASS** — includes active-room phone revocation, origin rejection, and durable operator PC revocation |
| `WebRtcMediaChecks` | **PASS** — VP8, 26 packets, 18 frames, control after stop, ICE restart |
| `WebRtcDataChannelChecks` | **PASS** — Android zero-retransmit and browser lifetime motion forms |
| `PairingCheck --presentation` | **PASS** |
| `flutter build apk --release --target-platform android-arm64` | **PASS** — 67.6 MB, debug-signed test artifact |
| `flutter build appbundle --release` | **PASS** — 76.3 MB, debug-signed test artifact |

Not run: Android Gradle/AAB/release build, Windows installer, physical devices, TURN.

## 15. Physical Test Results

**NOT EXECUTED.** No Android device, projector, TURN server, or clean Windows VM was available.

Required manual matrix:

- [ ] Clean Windows install/pair/control.
- [ ] Android install/upgrade/re-pair.
- [ ] Reboot Windows and reconnect without QR.
- [ ] 1-hour and 24-hour reconnect.
- [ ] Revoke during pointer, keyboard, and screen streaming; measure latency.
- [ ] Forced TURN over mobile data/CGNAT; 60 minutes.
- [ ] Screen first frame, five minutes, stop/re-share.
- [ ] Presentation next/previous/laser/aim/end on a projector.
- [ ] Mixed DPI/multi-monitor.
- [ ] Lock/UAC/sleep/resume.

## 16. Deployment Requirements

To deploy a real service, the owner must provide/approve:

- A domain and DNS control.
- A TLS-terminating HTTPS/WSS endpoint.
- A host/container platform and regions.
- TURN hostname, certificate, shared secret, relay IPs, quotas.
- Secret storage/rotation.
- Database/backups (or an explicit single-instance pilot limitation).
- Monitoring/alerting and an incident contact.
- Privacy/legal approval and a license decision.

No public deployment was performed or claimed.

## 17. Remaining Blockers

1. Stable endpoint and TURN not deployed.
2. Windows installer/signing absent.
3. Android upload key/AAB/Play access absent.
4. No update/rollback.
5. No physical acceptance evidence.
6. No independent security review.
7. Privacy/license/support/SBOM/monitoring/backups incomplete.
8. PC revocation administration lacks an audit log/self-service console.
9. Quick Tunnel input remains non-E2E; consumer builds must use WebRTC/DTLS only.
10. Presentation DPI/COM-worker/wake-lock refinements remain.

## 18. Release GO/NO-GO

| Gate | Decision |
|---|---|
| Internal development | **GO** |
| Closed alpha (external) | **NO-GO** |
| Private beta | **NO-GO** |
| Public beta | **NO-GO** |
| GA | **NO-GO** |

The P0 authorization/revocation defects are closed in code and automated tests. External release remains blocked by distribution, infrastructure, privacy/legal, and physical verification.

## 19. Recommended Next Actions

1. Run the physical matrix on a real Android device and Windows PC; measure revocation latency and reboot reconnect.
2. Deploy a stable signaling/TURN environment under owner-approved credentials; verify forced relay and restart persistence.
3. Create the Android upload key/AAB and Windows signing identity/installer; test clean install/upgrade/uninstall.
4. Add PC revocation/rotation and a revocation audit event.
5. Finish privacy/license/support/SBOM, then add monitoring/backups before any external alpha.
