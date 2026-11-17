# RemoteLink network migration

## Audit

| Current path | What it does | Migration |
| --- | --- | --- |
| `Start-TailscaleDev.ps1` and `TAILSCALE_DEV_TEST.md` | Find the Tailscale CLI, read the PC's MagicDNS name, and configure the development tray. Tailscale Serve terminates HTTPS on the private `.ts.net:8443` address and forwards to Windows loopback port 5080. Both devices must be on the same tailnet. | Keep as an optional developer tool until native remote control passes the release checks. |
| Windows tray Tailscale mode | Selects loopback when `RemoteLink__TailscaleHost` is configured, displays the external controller URL, and skips LAN interface changes. | Replace in the production path with an outbound connection to a RemoteLink-owned HTTPS/WSS service. |
| Windows companion Tailscale mode | Validates the configured hostname and port, requires the HTTPS proxy header, rejects Funnel requests, and serves the same controller and WebSocket over the proxy. Tailscale supplies reachability, not RemoteLink device authorization. | Keep the existing private developer path. Never forward the LAN input endpoint to the public internet. |
| Local pairing, controller and input | Windows approves a short-lived invitation. HTTPS mode remembers a phone with a non-exportable browser key and a DPAPI-protected Windows record. Short-lived control tickets and a single active lease gate the authenticated WebSocket. Input is parsed, rate limited, and sent only to the unlocked Windows desktop. | Keep LAN intact. Reuse pairing concepts, browser UI, input messages, input validation and the Windows lock rule. Replace only the remote transport and enrollment flow. |
| Native signaling prototype | Ephemeral room tokens, approval, REST offer/answer and short-lived coturn credentials. WebRTC negotiation is a module. The Windows companion and phone controller do not use it yet. | Use authenticated WSS for negotiation. Add durable device identity before linking the peer connection to input. |

## Architecture and delivery order

1. **Signaling.** Both endpoints connect outbound to the RemoteLink HTTPS origin. Use WSS for SDP and trickle ICE. Scope tokens to a role, room and lifetime. Cap admission, message size and candidate count. Keep the first release single region and collect metrics before adding regions.
2. **Identity.** Generate a PC key per installation and protect it with DPAPI. Use the existing browser key approach for the phone. Verify public-key possession with fresh, single-use challenges. The PC separately approves first pairing. Persist the binding and revocation. Issue new session credentials on reconnect, and bind WebRTC fingerprints to the approved keys and connection nonce. A signaling room token alone must never authorize Windows input.
3. **Transport.** Prefer a direct WebRTC path. ICE checks local and STUN-discovered addresses, with RemoteLink-managed coturn available for carrier-grade or restrictive NAT. Offer TURN via UDP and TCP/TLS. The same flow applies to the same Wi-Fi, different Wi-Fi, cellular, and different regions. The existing LAN controller remains available.
4. **Recovery.** Monitor the channel heartbeat and ICE state. Stop sending input when the path drops. Allow a short grace period, then restart ICE with fresh signaling credentials, and rebuild the peer if needed. Use capped jittered retries. On disconnect, lock, expiry or revoke, close the Windows input lease and the channel. A stale approved room must not restore a revoked phone.
5. **Release.** Package a Windows WebRTC peer and the phone controller under the official HTTPS origin. Keep the PC awake and the companion running. Remove Tailscale instructions from the user setup after cross-network Android-to-Windows acceptance.

## Infrastructure and cost

- A prototype can colocate signaling and coturn on one public IPv4 VM with DNS, HTTPS and TURN TLS certificates. An entry VM starts around US$4/month at DigitalOcean. This is a pricing reference, not a sized deployment quote. Budget separately for domain renewal, durable identity storage, backups, monitoring, and any bandwidth overage. Production capacity and cost depend on measured load.
- Signaling traffic is small. TURN costs scale with the fraction of connections relayed, bytes per session, concurrent allocations and selected regions. Track ingress and billable egress at the relay. Provision RAM and bandwidth from pilot measurements, then add regional relays where latency or availability requires them.
- Operations include TLS renewal, TURN secret rotation, firewall and egress rules, abuse limits, health alerts, deploys and database restores. TURN needs a public address, TLS/TCP and UDP listeners, and a bounded relay port range. Track aggregate metrics without retaining SDP, tokens, input, or raw candidate addresses in logs.

## Acceptance matrix

Run real Android-to-Windows sessions on the same Wi-Fi, different Wi-Fi, phone mobile data with PC Wi-Fi, and geographically separate networks. Include direct ICE, forced TURN, CGNAT where available, Wi-Fi-to-cellular switching, temporary loss, revocation, and graceful disconnect. Record time from Connect to an accepted Windows input, pointer response latency, loss or late updates using application sequence counters, time to restored input, and TURN egress. Use WebRTC candidate-pair stats to classify the selected path. Report device, network, region and repeat count. Builds and local signaling checks are separate evidence.

References: [WebRTC](https://www.w3.org/TR/webrtc/), [ICE](https://www.rfc-editor.org/info/rfc8445/), [STUN](https://www.rfc-editor.org/info/rfc8489/), [TURN](https://www.rfc-editor.org/info/rfc8656/), [WebRTC stats](https://www.w3.org/TR/webrtc-stats/), [VM pricing](https://www.digitalocean.com/pricing/droplets).
