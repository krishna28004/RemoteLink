# Pointer Performance Report

## Scope and evidence

No Android phone is attached to ADB, so the Flutter app could not be run for a 60-second physical-device pointer test during this engineering pass. Flutter transport frequency, queue depth, delivery counts, handset CPU/RAM, Windows input latency, and Flutter end-to-end pointer timing remain **NOT TESTED**.

The values below come from the user’s earlier PWA diagnostics screenshots. They are useful historical comparison data, not measurements of the current Flutter app.

| Historical controller/transport | Reported measurements |
|---|---|
| PWA HTTP fallback | 3,432 touch samples; 903 events sent; 900 HTTPS accepted; 2,284 coalesced; 0 motion dropped; queue 1 (peak 3); 2 connection drops; 3 WebSocket startup failures; queue wait median 1.2 ms / P95 178.7 ms / max 2,267.5 ms; round trip median 9.7 ms / P95 125.8 ms / max 2,279.7 ms; server processing median 0.4 ms / P95 7.6 ms / max 20.7 ms. |
| PWA WebSocket | 13,099 touch samples; 8,740 events sent; 1,142 HTTPS accepted; 2,994 coalesced; 0 motion dropped; queue 0 (peak 2); 6 connection drops; 6 WebSocket startup failures; last unexpected disconnect reported as app resumed after a stale connection; queue wait median 0.1 ms / P95 57.5 ms / max 3,117.3 ms; round trip median 10.1 ms / P95 125.9 ms / max 4,072.1 ms; server processing median 0.4 ms / P95 0.7 ms / max 9.4 ms. |

The screenshot explicitly defined round trip as network plus server response, not screen-to-pointer latency. It cannot establish one-way or physical cursor latency. The user reported WebSocket felt somewhat smoother than the earlier fallback. The reported long-tail delays and stale-connection drops are consistent with an intermittent connection/lifecycle issue; the evidence does not isolate the precise cause.

## Current Flutter path by source inspection

- Touch movement is read by Flutter pointer callbacks, accumulated as relative deltas, scaled, and flushed by a 16 ms timer.
- Two-finger movement produces scroll events.
- The client sends JSON frames over a WebSocket and obtains a one-use control ticket over HTTPS first.
- Windows validates the input through the existing parser/session and rate limits before calling `SendInput`.
- The Flutter app now has a Connection Diagnostics panel. It reports WebSocket connection state, locally generated pointer samples, movement frames submitted, coalesced samples, failed submissions, Windows accepted-event counts when the companion supports them, a bounded heartbeat RTT distribution, 16 ms timer schedule excess, last Windows input-apply duration when supported, and interruption count.
- RTT sampling permits only one outstanding heartbeat measurement, avoiding the previous possibility of pairing a response with a later ping.
- The Windows source now includes accepted-event and last input-apply timing fields in heartbeat replies. This Windows code change has **not been built or deployed** in this environment because no .NET SDK is installed; with the existing companion, Windows counters will display as unavailable while Android-side timings still work.
- Dart's WebSocket API does not expose the underlying send-buffer depth. The UI reports that limitation instead of presenting a fabricated zero. Therefore network queue depth remains **NOT MEASURABLE** from this implementation.
- Movement coalescing still sums relative dx/dy deltas before sending; no movement frequency or sensitivity tuning was made without physical evidence.
- The Flutter client does not implement the PWA’s HTTPS input fallback; a WebSocket failure is surfaced as a connection failure.

## Automated verification and build

- Dart static analysis: **PASSED**, no issues reported.
- Flutter unit tests: **PASSED**, 5 tests.
- ARM64 release APK: **BUILT**, 25,318,441 bytes (24.1 MiB), package `io.github.krishna28004.remotelink_android`, version `0.2.1+3` (version code 2003).
- APK SHA-256: `8516AF29BE39C6882D082C2049CCC692F90C00BD97CBB6F4FDFDFDFE794C6603`.
- APK signature: verified; it matches the earlier local Android-debug signing certificate. It is a test build, not a Play Store release signature.
- ADB devices: none attached. No physical install, 60-second session, or visible-cursor latency measurement was performed.
- Windows companion build/tests: **BLOCKED** because only .NET 8 runtimes are installed; no .NET SDK exists at the system or checked local paths.

## User-provided physical Flutter diagnostic capture

The user supplied a screenshot from the installed Flutter application while connected to `192.168.1.3` over the local Wi-Fi path:

| Metric | Observed value | Interpretation |
|---|---:|---|
| Transport/status | WebSocket / Connected | The Flutter controller used the direct local WebSocket path. |
| Pointer samples | 6,996 | Touch callbacks processed by Flutter. |
| Movement frames submitted | 3,599 | About 60 frames/second were accepted by the Dart WebSocket `add` call. This is not a receiver acknowledgement. |
| Coalesced samples | 3,397 | Relative deltas were accumulated before frame submission; the arithmetic is consistent with the sample and frame totals. |
| Locally dropped submissions | 0 | No failed `send()` call was counted. This does not rule out TCP delay or remote loss. |
| Windows accepted counts/apply timing | Unavailable | The installed companion predates the telemetry payload; the screenshot shows em dashes. |
| Heartbeat RTT | Median 6.8 ms; P95 109.5 ms; max 1,187.2 ms | The long tail shows at least one large round trip during the sampled session. It is not a measurement of pointer latency, and no timestamped correlation with a visible stutter was supplied. |
| 16 ms timer schedule excess | Median 0.0 ms; P95 0.3 ms; max 35.8 ms | The timer was close to target for most intervals, with a rare scheduling delay. |
| Unexpected disconnects | 0 | The WebSocket remained connected in the captured interval. |

This makes intermittent network/transport delay a stronger candidate than persistent Flutter timer slowness. It does not prove the exact lag source because the capture lacks Windows receiver timing, WebSocket buffering, and a report of whether a visible pointer stutter coincided with the RTT spike. The WebSocket API does not expose its send queue depth, so the app cannot distinguish a brief network stall from a remote processing stall using that counter alone.

## Required physical test

Install the versioned ARM64 test APK in place over the existing RemoteLink app (do not uninstall or clear data), connect to the same awake PC over Wi-Fi, expand **Connection diagnostics**, and keep moving continuously for 60 seconds. Record the final transport, generated samples, submitted frames, coalesced/dropped counts, median/P95/max heartbeat RTT, timer schedule excess, and any disconnects. Windows counts and apply timing require the updated Windows companion to be built and running. Note when stutters occur relative to disconnects. Compare with historical PWA values only under the same PC and Wi-Fi conditions. Do not infer visual latency from RTT.

**Conclusion:** a user-provided physical Flutter diagnostics capture is **VERIFIED**, but visible cursor smoothness is not objectively measured. This capture points to a mostly punctual Flutter frame timer and a high-tail heartbeat RTT; it does not prove RTT caused a visible stall. Historical PWA data also showed rare multi-second round trips and stale-connection drops, with low usual server processing time. Do not claim the pointer lag is fixed. Do not tune sensitivity or frame frequency from this capture alone. A separate movement path using the existing unreliable WebRTC motion DataChannel is the most promising architecture to reduce reliable-transport head-of-line delay, but it remains a prototype integration and must be measured against this WSS LAN baseline before claiming improvement.
User follow-up for the captured same-Wi-Fi test: pointer movement did not visibly stutter. The captured diagnostic counters remain as reported below; heartbeat RTT is not cursor latency. Do not interpret the high RTT maximum as proof of visible stutter or apply further tuning without a reproduced symptom.
