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

## Standalone tray and Presentation Mode, 21 November 2026

| Scenario | Result | Evidence |
| --- | --- | --- |
| Private HTTPS and managed trust | PASS - automated on Windows | Schannel completed TLS with the saved QR certificate authority after the leaf changed to a new IP. The existing device tests covered signed challenges, replay, revocation and duplicate leases. The phone still needs a current address. |
| Windows sign-in startup and first QR scan with the new tray | NOT TESTED on a physical paired session | An older tray was active. Close it before starting the new executable. Sign out and back in to check the current Windows startup preference. |
| Saved Quick Tunnel startup route | PASS - automated | Ordinary reconnect puts the existing input route first. An explicit desktop-view request still tries WebRTC first. The time saved has not been measured on a phone. |
| Start, Next, Previous and End in PowerPoint | PASS - actual desktop input | Production Windows input opened a blank slideshow, advanced to slide 2, returned to slide 1 and separately closed an active show. It rejected input while Chrome or the PowerPoint editor lacked the required focus for the action. |
| Presentation command authorization and Android button behavior | PASS - automated | Windows checked the ordered route, foreground policy and duplicate IDs. The Flutter widget waits for an acknowledgement and ignores repeated taps while a command is pending. |
| Presentation from a connected Android phone | NOT TESTED | No handset appeared in ADB. |
| Presentation laser and unattended cellular reconnect after a Quick Tunnel restart | PENDING | Laser needs implementation. Unattended cellular reconnect needs a stable service address. |

Flutter analysis and all 18 Flutter tests passed. The Windows companion and standalone tray Release publish passed. Windows protocol and device-store checks passed.

## Presentation laser validation

| Scenario | Result | Evidence |
| --- | --- | --- |
| Open and navigate a slide show from the Windows input implementation | PASS - actual PowerPoint | Start opened slide 1, Next reached slide 2, Previous returned to slide 1 and End closed the show. |
| Toggle the native laser and aim | PASS - actual PowerPoint | PowerPoint reported that the laser was enabled. Two normalized coordinates moved the cursor on the slide show. Turning the laser off cleared PowerPoint's laser state and blocked further aiming. |
| Laser focus guard and session teardown | PASS - actual PowerPoint | Enabling in the editor was rejected. Closing the active Windows input session restored the arrow while the slide show was in front. |
| Android presentation and aiming pad | PASS - automated | Flutter verifies that awaiting acknowledgement blocks duplicate slide commands, the pad waits for Windows confirmation, and the switch and drag send the expected actions. |
| Laser capability and toggle acknowledgement over WebSocket | PASS - automated | An isolated approved session advertised the capability and acknowledged its laser-off command. Pairing, heartbeat, reconnect and revocation also passed. |
| Physical Android-to-PowerPoint session | NOT TESTED | No Android device was available over ADB. |
| Multi-monitor Presenter View and mixed DPI | NOT TESTED | A foreground full-screen PowerPoint slide show was used for the live test. |

Android 0.2.12+14 and the Windows standalone tray both support the laser. Flutter analysis and all 19 Flutter tests passed.
