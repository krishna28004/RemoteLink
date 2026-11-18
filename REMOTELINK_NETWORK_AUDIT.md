# RemoteLink network audit

Audit date: 17 November 2026. No public endpoint or successful outside-network test was found.

## Definitive answer

**No: this checkout does not currently establish Android-to-Windows control over mobile data.** The user has confirmed local phone-to-PC control on the same Wi-Fi. That is local HTTPS control, currently able to fall back to authenticated HTTPS POST input. It is not proof of public signaling, NAT traversal, or remote input.

## Runtime evidence

- The saved Windows `RemoteLink/remote-service-address.txt` was absent; no RemoteLink-related service environment variables were present in the inspected process environment.
- A process snapshot showed the tray application. An early socket snapshot showed local companion port 5078; a later snapshot showed no listeners at 5078, 5090, 3478 or 5349. Runtime state therefore changed during the audit. No public signaling or TURN service was observed.
- The Oracle/DuckDNS deployment templates have since been removed at the user's request. No public endpoint is configured; the temporary Cloudflare Quick Tunnel is prepared but has not yet been started or tested.
- No public service domain was configured in the local tray settings, so no real RemoteLink hostname could be resolved or probed without inventing one.

## Architecture classifications

| Class | Status | Evidence |
|---|---|---|
| A. Local LAN only | **Working and user-reported** | Phone and Windows on same private Wi-Fi; companion at private IPv4:5078. LAN pairing/WebSocket automated regression passed. |
| B. Local HTTPS control | **Working and user-reported** | Phone `/health` returned ready without certificate warning, and user reports app control connected. Secure WSS failure is why the HTTPS fallback path was added; the active path was not captured during this audit. |
| C. Public HTTPS signaling | **Not deployed** | No service address configured, no local listener at 5090, and examples are placeholders. |
| D. Direct WebRTC across networks | **Prototype only** | SDP/ICE and peer negotiation code exists. No real peer candidate pair was recorded. |
| E. TURN-relayed WebRTC across networks | **Not established** | Coturn template and credential generation exist, but no reachable relay, allocation, or selected relay candidate was verified. |
| F. Fully functional mobile-data remote control | **Not implemented/verified** | No public signaling/TURN and no cross-network test. |

## Answers to connectivity questions

1. **Signaling service running locally or deployed publicly?** Source exists; runtime service was not observed at 5090. No public deployment evidence.
2. **Real public HTTPS endpoint?** None configured or established by this audit.
3. **Public DNS?** No stable RemoteLink domain is configured. A Quick Tunnel would provide a temporary hostname only while running.
4. **Reachable from outside the home network?** Not tested; no public endpoint to test.
5. **Internet WebSocket signaling?** Not established. Local WSS code exists, but the user’s local WSS handshake failed before the endpoint accepted it.
6. **Windows authenticated outbound presence?** `RemoteInbox` implements outbound PC auth and heartbeat; no remote origin is configured locally, so it cannot be active in the normal tray.
7. **Remote PC discovery?** Registry presence and phone-side saved-PC code exist; end-to-end use requires public service and has not been verified.
8. **Trusted phone session without a new invitation?** Remote request/mailbox APIs exist and are unit-checked; not proven end-to-end. Local HTTPS remembered identity is a separate local flow.
9. **Windows receive/routing?** Remote preview code can create a room for a pending phone request; normal tray integration is incomplete and not live-tested.
10. **WebRTC linked to real Windows input?** Prototype receiver maps channel messages to the shared validator/input lease; not verified on a real Android-to-Windows session.
11. **Reachable STUN?** Client configuration asks for a STUN URL derived from configured TURN host; the host is placeholder-only here.
12. **Reachable TURN?** No server/listener observed.
13. **TURN allocation?** Not tested and no relay host configured.
14. **Selected direct or relayed pair?** No candidate-pair report exists; cannot classify.

## Required for a real mobile-data test

- A running, reachable HTTPS/WSS signaling service with a real domain and certificate.
- A reachable coturn host with firewall/security-group rules and working UDP/TCP/TLS relay ports.
- The same configured public origin and TURN secret/host on PC and service, kept private.
- Windows companion remote inbox enabled and authenticated, and phone/PC identities approved.
- Test with phone Wi-Fi disabled, then verify connected candidate type (`host`, `srflx`, or `relay`) and actual Windows input.

The temporary Quick Tunnel avoids a VPS but requires the PC to stay awake and online, uses a changing hostname, and does not provide TURN or a stable always-on service.

## User-reported update — 19 November 2026

The user reports that the newly installed Flutter app controlled the Windows PC successfully and smoothly while the phone used mobile data and the PC used Wi-Fi, after starting the Cloudflare Quick Tunnel and pairing again. This verifies that the current temporary tunnel path can carry real control across those two networks in the user's setup. It does **not** verify direct WebRTC, TURN, different geographic regions, unattended reconnection, or availability after the PC/tunnel stops; no independent packet or candidate-pair capture was collected.

Current connectivity answer: **yes, the user has demonstrated remote control across mobile data and PC Wi-Fi through the temporary public Cloudflare tunnel.** There is no fixed distance limit while both sides have internet access, but performance depends on the tunnel path, cellular/network conditions, and Cloudflare routing. The PC must remain awake with the companion and `cloudflared` tunnel running. Quick Tunnel addresses can change after restart, and the phone may need a fresh pairing QR when that happens. This is a development bridge, not a permanent RemoteLink cloud service. Direct WebRTC and TURN remain unverified and are not what this successful tunnel test proves.
