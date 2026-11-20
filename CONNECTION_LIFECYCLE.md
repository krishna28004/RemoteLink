# Connection lifecycle

Pairing persists the phone key and the approved PC details. The local companion issues signed-challenge sessions. The service independently authenticates and routes a remote request to the normal tray. The room uses fresh tickets before ICE and peer authorization.

For saved PCs, try the certificate-pinned private IPv4 endpoint first. An explicit Connect for screen view action prefers WebRTC. A public controller address is a fallback when complete remote identity exists. A failed client closes before the next attempt. Limits are 5 seconds for private LAN, 40 seconds for WebRTC, and 15 seconds for a saved public controller. These are ceilings, not performance targets. Revocation and pause remain server-side decisions.

Recovery currently uses foreground lifecycle and transport disconnect notifications. Retry spacing uses jitter over 2, 4, 8, 16 and 30 seconds, then stops for manual selection. Background service or immediate network-interface handoff is not implemented. Saved addresses still need a stable service or a future authenticated discovery mechanism to survive endpoint changes.

Physical acceptance: pair once, connect on LAN, disconnect, choose the saved PC on cellular, switch networks during input, restart the tray without changing the service hostname, and revoke. Record path, time to authentication, time to session ready, first accepted input and any duplicated input.
