# RemoteLink connectivity test matrix

Audit date: 17 November 2026; user-reported update: 19 November 2026. “Not tested” means not executed during this audit. User reports are labeled separately from automated checks.

| # | Scenario | Required configuration | Can test now? | Expected result | Actual result / status | Missing dependency |
|---|---|---|---|---|---|---|
| 1 | Laptop Wi-Fi + phone same Wi-Fi | Companion, current HTTPS certificate; HTTP only for trusted LAN preview | Yes | Pair/authenticate, control mouse and keyboard | User previously reported local control works; LAN pairing/WebSocket regression passed, but this run did not exercise Android input. **User-reported pass; not re-run** | Live Android run for repeatable result |
| 2 | Laptop Wi-Fi + phone different Wi-Fi | Public signaling HTTPS and TURN/STUN; approved identities | No | PC discovered and connected without invitation; actual input | **Not tested** | Deployment and firewall |
| 3 | Laptop Wi-Fi + phone mobile data | Awake PC, Windows companion, running Cloudflare Quick Tunnel, approved phone | Yes | Trusted phone controls PC over the public tunnel | **User-reported pass on 2026-11-19; smooth control observed. Not independently measured; no direct WebRTC/TURN claim.** | Stable hostname and always-on service for unattended use |
| 4 | Laptop hotspot + phone on another network | Same as #2, laptop reachable via outbound presence | No | Remote control through direct ICE or TURN | **Not tested** | Public service, TURN; hotspot CGNAT may require relay |
| 5 | Temporary Wi-Fi interruption | Active local/remote session | Yes locally | Input stops promptly, then bounded safe reconnect | **Not tested** | Device run and timing logs |
| 6 | Wi-Fi to mobile-data switch | Public deployment and active remote session | No | WebRTC ICE restart or fresh session after network change | **Not tested** | ICE restart/reconnect implementation and public service |
| 7 | Mobile-data to Wi-Fi switch | Public deployment and active remote session | No | Reconnect without re-pairing, no stale input | **Not tested** | Same as #6 |
| 8 | Direct WebRTC | Public signaling, STUN, both devices online; candidate report | No | Selected direct host/srflx pair and actual Windows input | **Prototype only; not tested** | Deployed signaling, actual candidate stats |
| 9 | Forced TURN relay | coturn reachable, forced relay policy, TURN allocation logs | No | Selected `relay` candidate and actual input | **Not tested** | coturn, ports, public IP mapping |
| 10 | Windows companion restart | Local active session; remote deployment for remote variant | Yes locally | Old lease ends; approved identity reconnects safely | Pairing/session replacement is covered by automated checks; actual companion process restart during phone input **not tested** | Real-device restart exercise |
| 11 | Windows sleep and wake | Laptop on AC/battery, active phone session | Yes | Input stops while asleep and recovers safely after wake | Tray has power/network handlers; **not tested** | Physical sleep/wake exercise |
| 12 | Phone browser/app restart | Paired phone and HTTPS same origin | Yes | Stored browser key reauthenticates; app reconnects | User reported closing/reopening then connection; **user-reported pass, not measured** | Repeat with identity continuity logs |
| 13 | Revoke device during active session | Active approved session; tray revoke | Yes locally | Input stops immediately and future auth is denied | Registry and session revoke automated checks passed; real phone active-session revoke **not tested** | Live device run |

## Checks run in this audit

- `ProtocolChecks`: 22 input protocol cases and 5 Windows mapping checks passed.
- `DeviceStoreChecks`: DPAPI storage, signatures, replay rejection, persistence/restart, revoke, session replacement, fallback lease authorization and duplicate prevention passed.
- `RemoteRegistryChecks`: identity registration/authentication, challenge replay/expiry, presence, routing/ownership, request expiry, revocation and credential expiry passed.
- `PairingCheck.mjs`: local health, pairing, origin, WSS heartbeat, duplicate prevention, reconnect and revocation passed.
- Release builds for companion, tray and signaling service: passed, 0 warnings/0 errors.
- JavaScript syntax checks for local controller and remote WebRTC client/modules: passed.

Automated source/loopback checks are not substitutes for the external network and physical Android cases above.

## Product milestone update, 21 November 2026

| Scenario | Result | Evidence or next test |
| --- | --- | --- |
| Android candidate installation, QR, approval and desktop input on prior build | PASS - physical device | User observed installation, pointer, clicks, keyboard and tunneled mobile-data control. Repeat against current candidate. |
| Windows desktop capture and outbound VP8 | PASS - physical device, Windows sender only | The Windows log recorded a capture track, video source attachment, encoded frames and sent packets on a direct peer. |
| Frame display and five-minute Screen View | BLOCKED | No Android listed by ADB. Requires direct phone observation or instrumentation. |
| Windows WebView2 repeat initialization | FAIL | At least one recorded run stopped with COM 8007139F. |
| Loopback staging registry and WSS signaling | PASS - automated | Registry constraints, authenticated offer/answer, origin rejection and end-of-candidates regression. |
| Native Android route ordering, finite backoff and paused session handling | PASS - automated | Five connection policy cases. |
| Same saved PC over both LAN and mobile data | BLOCKED | Physical devices and stable signaling address. Verify the same approval and no QR rescan. |
| Different Wi-Fi, forced TURN and cellular recovery | BLOCKED | No verified deployed TURN or stable signaling environment. |
| Windows installer fresh install/repair/uninstall and reboot startup | NOT TESTED | Installer not implemented. |
| Public release signing and distribution | NOT TESTED | Publisher signing and download channel pending. |
| PowerPoint commands, laser, DPI, projector, lock and duplicate handling | NOT TESTED | Presentation feature not implemented. |
| Physical route timing, first accepted input and CPU/RAM | NOT TESTED | Record repeated trials with a current phone build. |

Flutter analysis passed and all 16 tests passed. The tray and signaling release builds passed with no warnings or errors. Windows protocol, DPAPI device store, registry, browser-origin allowlist and authenticated signaling checks passed. This does not validate a physical handset on the new candidate.
The 0.2.10 ARM64 APK built successfully and matched the prior preview signing certificate. Current physical installation, sign-in and connection tests remain open.
