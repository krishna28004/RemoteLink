# Pointer latency diagnostic report

Audit date: 17 November 2026. User reports intermittent pointer lag/stutter. The newly built diagnostic package records bounded client-side touch samples, queue depth/wait, HTTP acknowledgements, round-trip and server-processing distributions, coalescing, drops, and connection failures. **It has not been run on the real Android phone yet**, so no measured phone latency, CPU, memory, or before/after result is claimed.

## Current path

The user confirmed local HTTPS health and reports the installed phone controller now connects. The most recent connection diagnostic showed WSS could fail before the endpoint accepted it; the controller then tries the HTTPS fallback. The running connection type could not be read from the live phone, so current transport is **not confirmed**.

### Local PWA path (source inspection)

1. Android browser/PWA pointer events are handled on the JavaScript main thread in `windows-companion/wwwroot/controller.js`.
2. `pointermove` accumulates **relative** `dx/dy` from successive `clientX/clientY` values; `requestAnimationFrame` flushes at a minimum 16 ms interval (nominal maximum near 60 updates/s, subject to device refresh/main-thread scheduling).
3. WebSocket path serializes one JSON event per flush. It drops a send if the socket is not open or `bufferedAmount > 4096`; it does not wait for buffer drain or retain the latest absolute pointer position.
4. When pre-ready WSS closes with 1006, the client starts HTTPS fallback. Fallback POSTs individual validated JSON events sequentially; consecutive unsent movement events can be combined, but the queue is capped at 64. Each request has a 5-second timeout. The new diagnostic panel measures local queue wait and response round trip. The server reports processing duration through `Server-Timing`; those figures are not end-to-end pointer latency.
5. On Windows, ASP.NET routes the event to `ControlInputSession`, enforces JSON/type/range/rate limits and an authorized lease, then `WindowsInput.TrySend` calls the Windows `SendInput` API after checking the input desktop.

### Remote WebRTC prototype path

1. Remote PWA accumulates relative deltas and flushes at 16 ms.
2. `sendPointerMove` uses a separate unordered DataChannel with `maxPacketLifeTime: 100` ms and a 1024-byte buffered threshold. It sends relative motion and can drop motion when congested; the reliable ordered channel carries buttons/keys.
3. WebView2 receiver forwards `m:` motion frames and `r:` reliable frames. `RemotePilotForm` validates through `ControlInputSession` and the Windows input guard.
4. This is a prototype path; it was not connected to a public signaling/TURN service or verified on the Android phone in this audit.

## Likely contributors (inference, not measured diagnosis)

1. **HTTPS fallback request serialization is the leading code-based suspect if that is the active transport.** One request per movement flush adds request scheduling/round-trip overhead; responses are awaited sequentially. A slow response can create a queue. This fits intermittent lag, but no timestamps prove it is the cause.
2. **Relative motion plus dropped/backlogged events** can make pointer movement feel uneven. WebSocket path drops a new event when buffered data exceeds 4 KB; HTTPS queue caps at 64 and coalesces only adjacent queued movement. A source inspection found that the browser discarded the remainder when an accumulated relative delta exceeded the 512-unit per-message cap. The current untested build subtracts only the sent delta and schedules another flush for the remainder.
3. **Mobile main-thread scheduling** changes event generation cadence; the code does not use `getCoalescedEvents`, event timestamps, or a dedicated worker.
4. **Network jitter/Wi-Fi contention** cannot be separated from local input delay without measurements.
5. **Windows desktop scheduling/SendInput** is synchronous in the receiver path, but there is no receiver-side timing to show it is slow. No evidence currently points to coordinate scaling or duplicate input as the primary cause.

## Click reliability finding

Pointer movement is intentionally lower-priority in the remote WebRTC path. In the local HTTPS fallback, `send()` can return false when its 64-entry queue is full. The current untested build reports click/key enqueue failure in the UI, but it still lacks server acknowledgement and retry semantics for discrete actions. Keyboard submit clears text only when `send()` succeeds. This is a code-path risk, not a reproduced bug.

## Measurement gaps

The current build has bounded counters for generated/sent/coalesced/dropped events, HTTP acknowledgements, queue wait, round-trip median/P95/max, and server input processing median/P95/max. It does **not** have per-event movement sequence acknowledgement, synchronized client/server timestamps, one-way latency, actual screen-to-pointer latency, rolling CPU/memory or Android battery samples. No phone measurements have been submitted. WSS failure now logs whether its request reached the companion HTTP pipeline without logging cookies or tickets; the real Android WSS failure stage remains unknown until this package is tested.

## Diagnostic conclusion

Exact bottleneck remains **unproven**. If the phone is on HTTPS fallback, serialized request round trips are the strongest source-level latency risk. If WSS is active, mobile event scheduling, Wi-Fi jitter and buffer drops remain candidates. Remote WebRTC cannot be compared because no real session exists. Next, run repeated 60-second real-phone sessions using the new package, record transport and the bounded diagnostic distributions, then change scheduling or transport only where the measured bottleneck points. Discrete actions still need explicit delivery acknowledgement before release.

## First real-phone diagnostic snapshot

The user supplied a screenshot from `tray-phase1-wss-diagnostics` on 17 November 2026. The elapsed capture interval is unknown, so the totals cannot be converted into an event rate. The phone was connected through **HTTPS requests**, and the PC confirmed a WSS request reached its HTTP pipeline before HTTPS fallback took over.

| Metric | Screenshot result |
|---|---:|
| Touch samples / events sent / HTTPS accepted | 3432 / 903 / 900 |
| Motion coalesced / dropped | 2284 / 0 |
| Queue current / peak | 1 / 3 |
| Connection drops / WSS startup failures | 2 / 3 |
| Queue wait median / P95 / max | 1.2 / 178.7 / 2267.5 ms |
| Request round trip median / P95 / max | 9.7 / 125.8 / 2279.7 ms |
| Server input processing median / P95 / max | 0.4 / 7.6 / 20.7 ms |

The large queue-wait spikes track large HTTPS round-trip spikes; server input processing was much shorter. This supports serialized HTTPS delivery and/or network/request scheduling as the immediate cause of the observed delay. It does **not** measure screen-to-pointer latency or establish whether the spikes originate in Android, Wi-Fi, TLS/HTTP scheduling, or the PC network stack. The screenshot's last disconnect was `HTTPS request failed`.

The server was then updated to retain the last specific WSS rejection after fallback connects and to report whether it accepted the upgrade and sent the ready frame. The local WSS endpoint now requires **both** the approved browser session and a one-use ticket. Isolated pairing, WebSocket, DPAPI and input-protocol regressions passed. The updated package still requires a real-phone run to establish the Android failure stage and any before/after smoothness change.

The next real-phone screenshot showed the updated companion received the WSS request but recorded **no endpoint rejection, upgrade acceptance, or ready frame**. Source inspection found that the route accepted `GET` only. [Microsoft's ASP.NET Core WebSocket documentation](https://learn.microsoft.com/en-us/aspnet/core/fundamentals/websockets?view=aspnetcore-10.0) states that HTTP/2 WebSockets use `CONNECT` and that browser negotiation is automatic. The route now accepts `GET` and `CONNECT`; this is a strong root-cause candidate, not yet a confirmed Android fix. The next package logs the request method and needs a real-phone retest.

An isolated HTTPS test with a temporary CA verified the new HTTP/2 route: an unauthenticated extended CONNECT was rejected; an approved session plus one-use ticket completed the HTTP/2 WebSocket handshake, received `ready`, and returned `pong`. The test certificate and its temporary files were removed. This confirms server-side HTTP/2 routing and authentication in the test environment; it does not prove the Android browser now uses WSS or that pointer stutter is gone.

## First Android WebSocket result

The user opened `tray-phase1-http2-wss` and supplied matching PC and phone screenshots. The PC showed `Ready frame sent` and `Phone connected`; the phone showed **Transport: WebSocket**. The user reported that the pointer felt **a bit smoother** than before. This confirms the HTTP/2 route fix worked on the real Android phone for at least one session. It does not establish sustained smoothness or end-to-end latency.

The phone screenshot also showed 6 connection drops and 6 WebSocket startup failures since the page opened, with `App resumed after stale connection` as the last disconnect reason. Those totals may include earlier HTTPS fallback sessions and background/app-resume behavior. The displayed queue-wait, request round-trip, and server-processing distributions were cumulative across transport changes, so they **cannot** be used as WebSocket-only pointer metrics.

The next diagnostics build resets event/timing counters when each connection begins, labels the WebSocket heartbeat round trip separately from HTTPS request round trip, and records WebSocket send-buffer peak. A two-second heartbeat yields more samples during a one-minute trial while permitting only one outstanding ping. It remains a network/queue signal, not a direct finger-to-pointer latency measurement.
