# RemoteLink next development roadmap

Audit date: 17 November 2026. This roadmap is based on source/runtime evidence, not a claim that remote control is complete.

## Priority order

### Phase 1 — Measure and secure the working local controller

- Instrument the active transport with monotonically increasing event IDs, phone event time, companion receive time and post-`SendInput` time. Keep logs bounded and avoid storing text/key payloads or credentials.
- Expose active transport (WSS or HTTPS fallback), sent/coalesced/dropped counts and queue depth in Connection Details.
- Measure at least 60-second phone runs and report median/P95/max end-to-end latency, jitter, movement cadence and CPU/memory. Do not claim a target before measuring.
- Make motion latest-wins/coalesced under load; preserve reliable ordering for click, key and text events, and surface enqueue failure to the UI.
- Repeat Android same-Wi-Fi regression for movement, both clicks, scroll, keyboard, disconnect, restart and revoke.

### Phase 2 — Complete normal-tray persistent remote request flow

- Integrate remote inbox/presence with tray startup only after the user configures a trusted service origin.
- Confirm pending request creates a fresh room in the background and uses the already-approved phone identity without a second manual approval; retain explicit consent for first pairing.
- Add clean online/offline states, offline expiry, tray diagnostics, safe stop/revoke and bounded recovery after sleep/network changes.
- Verify this locally against a private test signaling service before external deployment.

### Phase 3 — Finish phone device management

- Provide an Android saved-PC picker with one-time pairing, connect/disconnect, online state, forget/revoke status, and multi-PC behavior.
- Harden browser identity persistence/loss/revocation and test Chrome PWA lifecycle. Native Android Keystore is a later Android app step; the present client is a PWA.
- Add QR pairing and safe recovery only after its security flow is defined.

### Phase 4 — Cross-network signaling and TURN deployment

- Use the temporary Cloudflare Quick Tunnel for a real phone-on-mobile-data pilot. Later implement stable public signaling/presence and select a TURN provider or host, then verify credentials, limits, monitoring, and security before deployment.
- Keep all live secrets out of Git and client assets. Validate deployment health, WebSocket upgrade, persistent storage, cert renewal, coturn allocation, quotas and relay egress restrictions.
- This phase requires manual cloud-account/VM setup and approval before creating or deploying resources. Free tier availability and bandwidth are not guaranteed.

### Phase 5 — Real remote validation

- Execute the full matrix: same Wi-Fi, different Wi-Fi, phone mobile data, laptop hotspot, forced TURN, network switching, Windows sleep/restart and mid-session revoke.
- Capture ICE selected pair type, connection time, pointer latency distribution, packet loss/jitter, reconnect time and relay bandwidth. Separate direct from relay results.
- Do not state remote control works until actual Android input reaches Windows over cellular and forced TURN has also been exercised.

### Phase 6 — Release packaging and polish

- Build a signed Android app if a native client remains desired; install/update/uninstall lifecycle, permissions and secure key storage need real-device QA.
- Produce a Windows installer with runtime prerequisite, startup option, upgrade/uninstall behavior, firewall explanation and code signing.
- Review privacy/security documentation, support diagnostics, accessibility, input failure UX and performance budget before release.

## Single most important next task

**Measure the local PWA pointer path on the phone and expose the active transport.** Current lag is user-reported and the source points to HTTPS request scheduling as a likely risk only when fallback is active. Instrument first, then choose whether to fix WSS, improve fallback coalescing, or prioritize the WebRTC DataChannel.

Phase 1 progress (17 November 2026): the local PWA now displays transport and bounded round-trip/queue counters, and HTTPS replies expose server processing duration. A real Android run is required to identify the active transport and collect a useful distribution. End-to-end screen-to-pointer latency remains unmeasured.

## Release gate

RemoteLink is not complete for the stated “control from anywhere” goal until a real phone on mobile data controls the awake Windows laptop, direct and forced-TURN paths are distinguished by candidate-pair evidence, reconnect/revocation are exercised, and latency has measured distributions.
