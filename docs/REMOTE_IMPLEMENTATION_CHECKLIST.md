# Remote implementation checklist

- [x] Inventory the source, README, security design, LAN parser and input lease, signaling routes, WebRTC module, PWA and existing checks.
- [x] Connect an opt-in Windows WebView2 peer to the existing validated input pipeline. Require identity proof and first-use local approval of the DTLS channel before acquiring an input lease.
- [ ] Confirm pointer movement, both click buttons, wheel and text input through the approved peer. Preserve the existing LAN launch.
- [x] Persist a DPAPI-protected PC installation key and ID, and a non-exportable browser P-256 key and phone ID. Add single-use signed PC and phone authentication, service-side phone binding/revocation, and expiring PC presence for the pilot.
- [ ] Replace five-minute invitations with persistent companion presence, authenticated phone connection requests, and signaling routed to the selected online PC. Keep signaling and TURN credentials short lived.
- [x] Add authenticated phone connection requests, PC-specific pending delivery, two-minute expiry, and phone-specific room retrieval to signaling.
- [x] Let the normal Windows tray maintain outbound authenticated presence and start a receiver for an approved phone's request, with identity verification before input.
- [x] Add remote approved-phone management and revocation to the normal tray.
- [ ] Let the normal Windows tray service pending requests, create fresh rooms, and start its receiver without opening the remote preview or asking for approval again.
- [ ] Move remote availability and device management into the normal Windows tray and add Android remembered-PC selection.
- [ ] Package and validate a dedicated Android client; the current remembered-PC control interface remains a browser/PWA.
- [x] Add an installable HTTPS app shell for the Android PWA without caching private API responses.
- [ ] Deploy HTTPS/WSS and coturn on operator-owned infrastructure and verify the production app across Wi-Fi, mobile data, TURN and network changes.
- [ ] Record connection time, pointer latency, reconnect time and relay bandwidth on real devices.
