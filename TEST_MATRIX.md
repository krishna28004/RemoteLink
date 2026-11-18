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
