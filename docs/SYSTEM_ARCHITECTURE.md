# System architecture

## Product connection

The phone may use mobile data while the Windows PC uses any internet connection. Both make outbound TLS connections to a hosted relay; the user does not open a router port, enter an IP address, or install a certificate on Android. The phone loads the controller from a normal HTTPS domain. The Windows companion keeps an outbound WebSocket connection and reconnects after a network change. The relay maps an authenticated device ID to the connected PC and forwards bounded control messages. If the PC is asleep, shut down, signed out, or offline, show that state clearly; the relay cannot wake it through the internet.

Phone (HTTPS/WSS) -> relay (public HTTPS domain) <- Windows companion (outbound WSS)

The companion alone converts validated commands into Windows input under the signed-in user's session. Keep the existing LAN listener for local development while migrating the controller transport to the relay. No public Windows listener is required for the product path.

## Pairing and trust

The PC displays a short-lived pairing code or QR. The phone signs in or proves possession of a device key, submits the code, and the PC confirms the request locally. The relay issues narrow, revocable device access. Enforce one active controller, rate limits, explicit permission scopes, expiration, and heartbeat timeouts. Store no raw input text or file contents in relay logs.

For the first internet milestone, relay traffic is protected by TLS and strong device authentication. Before file access or public release, add audited end-to-end encryption so the relay routes opaque messages and cannot read control or file content. A browser-only controller needs careful key storage and recovery design; an Android app may become preferable if background use and secure key handling matter.

## Transport choice

Start with a WebSocket relay because touchpad commands are small, ordered, and latency sensitive. Measure phone-to-PC input delay on mobile data. Consider direct WebRTC data channels only if relay latency or cost becomes a measured problem; direct connectivity is not guaranteed and may need TURN relay anyway.