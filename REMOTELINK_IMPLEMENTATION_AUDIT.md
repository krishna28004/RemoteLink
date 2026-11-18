# RemoteLink implementation audit

Audit date: 17 November 2026. Scope: committed source at `a5147cf`, current local configuration and process snapshot, and existing automated checks run during this audit. No application source was changed.

Status key (each row has exactly one): **IMPLEMENTED AND VERIFIED**, **IMPLEMENTED BUT NOT TESTED**, **PARTIALLY IMPLEMENTED**, **PROTOTYPE ONLY**, **NOT IMPLEMENTED**. “Verified” means the specific behavior was exercised by an automated check or a stated user-reported device test; it does not imply release readiness.

## A. Windows companion

| Feature | Status | Evidence and limit |
|---|---|---|
| Tray application and menu | IMPLEMENTED AND VERIFIED | `windows-tray/Program.cs`; tray process was present in the initial process snapshot. Tray build succeeded. |
| Background companion process | IMPLEMENTED AND VERIFIED | Tray launches packaged companion as a child and reads status; local listener was seen on 5078 in one snapshot. A later snapshot found no 5078 listener, so continuous availability is not established. |
| User sign-in startup | IMPLEMENTED BUT NOT TESTED | Current-user Run registry entry management exists; no sign-in/reboot test this audit. |
| Crash restart and network/sleep notification | PARTIALLY IMPLEMENTED | Tray has bounded restart and network/power event handlers. Actual crash, sleep/wake, and interface-switch recovery were not exercised. |
| Mouse movement injection | IMPLEMENTED AND VERIFIED | Shared parser and Windows `SendInput` mapping checks passed; user previously reported local pointer movement working. This does not verify remote WebRTC input. |
| Left/right clicks | IMPLEMENTED AND VERIFIED | Protocol mapping checks passed and the LAN UI emits click events; live click regression was not re-executed in this audit. |
| Scrolling | IMPLEMENTED AND VERIFIED | Parser/mapping exists and tests passed; live scroll not re-executed in this audit. |
| Keyboard text and special keys | IMPLEMENTED AND VERIFIED | Parser/key allowlist and mapping checks passed; live typing not re-executed in this audit. |
| Local phone authorization and session lease | IMPLEMENTED AND VERIFIED | `Pairing`, one-use tickets, approval, expiry, pause/revoke; `PairingCheck` passed. |
| Persistent local phone records and revoke | IMPLEMENTED AND VERIFIED | DPAPI `DeviceStore` tests cover persistence, signatures, replay and revoke. |
| Persistent remote PC identity | PROTOTYPE ONLY | `PilotIdentity` and DPAPI identity are used by remote preview/presence code, not the regular local companion’s session lifecycle. |
| Remote approved-device management | PARTIALLY IMPLEMENTED | Tray has remote device list/revoke path, but it needs a reachable deployed signaling service and was not live-tested. |
| Desktop lock/secure desktop restrictions | IMPLEMENTED BUT NOT TESTED | `WindowsInput` checks the default input desktop; lock/UAC behavior was not exercised. |

## B. Mobile application

| Feature | Status | Evidence and limit |
|---|---|---|
| Current local controller | IMPLEMENTED AND VERIFIED | `windows-companion/wwwroot`; user reports it connected on the phone over local HTTPS fallback. |
| Android installability | IMPLEMENTED BUT NOT TESTED | Web manifest, icons, and service worker exist. User says app is installed; this audit did not inspect Android install state. It is a PWA, not an APK. |
| Native Android project / Android Keystore | NOT IMPLEMENTED | No Gradle/Android Studio/Flutter project. Browser WebCrypto/IndexedDB are used instead. |
| Touchpad UI and sensitivity | IMPLEMENTED AND VERIFIED | Pointer/touch handlers, relative movement and sensitivity control exist; user reports working controls. Lag is reported. |
| Touch gestures | PARTIALLY IMPLEMENTED | Local PWA supports one-finger motion and two-finger scroll. No complete gesture suite such as configurable drag/long-press. Remote PWA has a narrower touch implementation. |
| Keyboard UI | IMPLEMENTED AND VERIFIED | Text form and special-key buttons exist; protocol/mapping tests pass. Live keyboard regression not re-executed. |
| Saved phone identity | IMPLEMENTED BUT NOT TESTED | Non-exportable P-256 `CryptoKey` is stored in IndexedDB; browser persistence/backup and Android browser lifecycle are not guaranteed by the application and were not tested here. |
| Saved PC selection in remote PWA | PARTIALLY IMPLEMENTED | One remembered PC and Connect button exist in `remote-signaling/wwwroot/mobile.mjs`; multi-PC listing/selection and real routed session are incomplete. |
| Status and reconnection | PARTIALLY IMPLEMENTED | Local WebSocket retry and HTTPS fallback exist. Remote WebRTC currently directs the user to open a fresh pairing link after loss; full ICE restart/recovery is not implemented. |

## C. Device pairing and security

| Feature | Status | Evidence and limit |
|---|---|---|
| First local pairing and approval | IMPLEMENTED AND VERIFIED | Short-lived invitation, PC comparison code and approval; `PairingCheck` passed. |
| QR pairing | NOT IMPLEMENTED | Current local pairing presents/copies a URL; no QR-generation path was found. |
| Persistent phone identity | IMPLEMENTED BUT NOT TESTED | Browser non-exportable P-256 private key with IndexedDB; automated browser identity test is absent. Remote registry checks exercise signatures at service layer. |
| Persistent Windows identity | PROTOTYPE ONLY | `PilotIdentity` uses DPAPI in remote pilot; normal LAN companion uses DPAPI-protected device registry but not a production account/device enrollment flow. |
| Signed fresh challenge and replay rejection | IMPLEMENTED AND VERIFIED | DeviceStore and remote registry checks passed, including consumed challenge rejection. |
| DPAPI credential/registry protection | IMPLEMENTED AND VERIFIED | DeviceStore check covers DPAPI protection and restart on this Windows user. |
| Explicit first approval | IMPLEMENTED AND VERIFIED | Local pairing check passed. Remote pilot has a first-use approval path in preview code; not exercised against phone in this audit. |
| Revocation | IMPLEMENTED AND VERIFIED | Unit/service tests prove registry revocation and session rejection. Real active Android session termination was not tested. |
| Session expiration | IMPLEMENTED AND VERIFIED | Automated checks cover remote credential and presence expiry; local pair/session expiry logic exists. |
| Secrets in client code | IMPLEMENTED AND VERIFIED | Source uses environment configuration and no live credential values were found in checked examples; only replacement placeholders are committed. |
| Secure account recovery / Android Keystore-backed secret | NOT IMPLEMENTED | Browser key can be lost when site data is removed; native Keystore integration absent. |

## D. Networking

| Feature | Status | Evidence and limit |
|---|---|---|
| Local LAN HTTP | IMPLEMENTED AND VERIFIED | Prior user-reported same-Wi-Fi control and pairing; local pairing/WebSocket regression test passed. HTTP is unencrypted and is preview-only. |
| Local LAN HTTPS | IMPLEMENTED AND VERIFIED | Private-IP certificate setup is present; user opened `/health` without a warning and reports controller connected. HTTPS does not imply internet access. |
| Local WSS control | IMPLEMENTED BUT NOT TESTED | WSS endpoint and client exist, but the recent phone failure showed WSS closing before endpoint acceptance. The user then reported the fallback connection working; active transport was not captured in this audit. |
| Authenticated HTTPS input fallback | IMPLEMENTED AND VERIFIED | Routes use HTTPS, origin and approved session checks, exclusive lease and shared parser/rate limit. DeviceStore security tests and LAN regression passed; user reports app connected. No latency data. |
| Public HTTPS signaling | NOT IMPLEMENTED | Public endpoint absent; deployment examples contain placeholders. No saved remote service address. |
| WebRTC signaling and ICE exchange | PROTOTYPE ONLY | Room, signaling tickets, SDP/ICE forwarding and browser peer code exist; five-minute pilot rooms. No live cross-network peer test. |
| WebRTC to actual Windows input | PROTOTYPE ONLY | Remote WebView2 receiver forwards authenticated/validated channel messages to `ControlInputSession`; no real phone-to-Windows WebRTC input test. |
| STUN | PROTOTYPE ONLY | ICE response constructs `stun:<configured-turn-host>:3478`; configured host is a placeholder in checked-in examples; no reachable STUN observation. |
| TURN | PROTOTYPE ONLY | Coturn templates and short-lived credentials exist; no server process, allocation, or relay candidate was observed. |
| Authenticated PC presence and session mailbox | IMPLEMENTED BUT NOT TESTED | Registry/mailbox code and automated tests pass. `RemoteInbox` exists, but no configured remote origin or deployed service was found at runtime. |
| Reconnect without new invitation | PARTIALLY IMPLEMENTED | Local HTTPS device authentication reconnect exists. Remote saved-PC request flow exists in source, but requires deployed service and Windows remote receiver; not end-to-end verified. |
| Network switching / ICE restart | NOT IMPLEMENTED | Remote client closes on channel loss and instructs a fresh invitation; no ICE restart implementation found. |
| Mobile-data accessibility | NOT IMPLEMENTED | No public endpoint/TURN and no successful external test. |

## E. Infrastructure

| Feature | Status | Evidence and limit |
|---|---|---|
| Signaling deployment | NOT IMPLEMENTED | systemd/Nginx/build files are templates only; no service process/listener at 5090 in runtime snapshot. |
| Public domain and DNS | NOT IMPLEMENTED | No stable RemoteLink domain or public origin is configured. The temporary Cloudflare hostname exists only while a Quick Tunnel is active. |
| Public HTTPS certificate | NOT IMPLEMENTED | Let's Encrypt scripts/templates exist but no deployed cert endpoint was observed. |
| TURN deployment | NOT IMPLEMENTED | coturn config/unit templates exist; no listener at 3478/5349 and no TURN allocation test. |
| Firewall/security group | NOT IMPLEMENTED | Guide describes required ports; no deployed host/firewall was inspected. |
| Monitoring and bandwidth estimates | PARTIALLY IMPLEMENTED | monitor script/template exists; no deployed measurements or quota alerts. |
| Production logs/diagnostics | PARTIALLY IMPLEMENTED | Local preview logs and limited service output exist; production redaction/rotation/alerting has not been validated. |

## Checks actually run

- Protocol checks: passed 22 protocol cases and 5 Windows input mapping checks.
- DeviceStore checks: passed DPAPI protection, signed challenges, replay rejection, restart persistence, revoke, replacement session, pause/resume, HTTPS fallback authorization and duplicate-lease rejection.
- Remote registry checks: passed PC/phone registration/authentication, replay/expiry/revoke, presence, routed mailbox ownership and repeated request behavior.
- LAN `PairingCheck`: passed health, approval, one-use invitation, origin checks, WebSocket heartbeat, duplicate prevention, reconnect and revoke.
- Release builds: companion, tray and signaling service succeeded with zero warnings/errors.
- JavaScript syntax checks: local controller, remote mobile client and WebRTC module passed.

These checks do not verify real Android WebRTC, public routing, TURN, or mobile-data control. See `TEST_MATRIX.md`.
