# Physical reliability and streaming matrix

All tests below are NOT TESTED for this repair. Previous user-reported working pointer control remains the baseline; it does not establish video acceptance.

| Scenario | Required evidence |
| --- | --- |
| Same Wi-Fi / different Wi-Fi / phone mobile data / PC Ethernet | Authenticated route, time to input, candidate pair, codec, first displayed frame |
| App force-close and reopen; reopen after 1h and 24h | Same saved PC and phone identity, fresh authentication, no QR, usable input |
| Windows reboot / backend restart | Same trusted bindings, fresh presence/session, no repeated approval |
| Network switching and temporary outage | Bounded recovery, one input lease, no stale callbacks |
| TURN-only | Relay selected and actual phone control/video; BLOCKED until TURN infrastructure is configured |
| Start/stop capture repeatedly while controlling | Explicit Windows consent, new rendered frames, pointer/keyboard unaffected |
| Windows locked / asleep | Correct unavailable behavior; no input or protected desktop capture |
| Device revoked | Active input/media terminated; future challenge/session rejected |
| Signaling unavailable after control connects | Existing authenticated control remains usable until peer/session failure or expiration |

For each run record Android/Windows versions, app revision, network and route, authentication result, app-open-to-input time, video start delay, frames decoded/displayed, recovery delay, failure stage, and pass/fail. Do not include keys, tokens, raw SDP, QR secrets, or screen contents in ordinary logs.

Manual sequence: start the updated Windows companion → open the paired Android app → verify input without a QR → request Desktop view → approve Share in Windows and select a screen → verify live changes for five minutes → stop/restart sharing without disconnecting input. Repeat app reopen after one hour and twenty-four hours. If the saved temporary tunnel address changed, record the infrastructure blocker rather than claiming durable internet reconnection.
