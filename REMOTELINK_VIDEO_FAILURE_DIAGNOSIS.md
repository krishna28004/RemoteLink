# RemoteLink video failure diagnosis

The Android message is selected when the active input client is RemoteLinkLanClient. The observed diagnostics identified WebSocket control. This occurs before the video widget attempts to render anything. Historical attempts failed at the room join or signaling authentication boundary. The newest Windows trace proceeds through signaling-open, remote-description, peer-connected and authorized control, then stops 92 ms after authorization. No capture request occurs in that attempt. The exact close initiator is absent from the old log.

A concrete connection race exists in the current Flutter code. The ready message completes the setup future on the reliable channel, but the app checks connected immediately after setup, requiring the separate motion-channel open notification as well. SCTP channel callbacks have no such ordering guarantee. The Windows bridge also terminates both control and video when the optional motion channel closes. Both paths can tear down a verified peer before the video picker appears. The log proves the failing stage and timing, but cannot by itself prove which path fired on the physical phone.

A separate video defect exists after authorization. Windows adds the first video source with addTrack after the original answer, which relies on the signaling socket still being usable for renegotiation. The shared helper closes the peer on signaling failure, so losing signaling can terminate already-working control. Flutter discards onTrack events before authorization and events without a stream. It also treats renderer resize as proof of display. These are independent sender and receiver defects.

Repair direction: negotiate a silent video transceiver in the initial answer, replace and remove only its source on owner-approved share and stop, retain early remote tracks before attaching them after authorization and owner consent, and keep motion-channel availability separate from reliable-session readiness. Automated checks must distinguish the transport and renderer from physical screen playback.

Capture uses WebView2 getDisplayMedia with the OS picker. The source is the chosen monitor or window and the browser owns capture and encoding. No evidence from the latest attempt implicates the OS picker, encoder, or cellular ICE path because the authorized session stopped before capture was requested.

## Reproduced signaling fault

Chromium can emit a non-null ICE candidate object with an empty candidate string to mark completion. The previous signaling server rejected it as invalid, exited the receive loop, and cancelled both signaling sockets. A test that signs in a fresh PC and phone, joins an approved room, and submits this marker before the answer timed out with the prior published server. The corrected server consumes this allowed marker without forwarding it to legacy Flutter peers, and forwards the subsequent answer. Real candidate length and count limits remain in place. This proves a transport defect on the exact signaling path. The historical device trace still cannot distinguish this mechanism from the independent motion-channel readiness race for every failed attempt.

The capture-start and renderer-state defects occur later. They cannot account for a run in which the Windows picker was never requested.

## Subsequent failed attempt

The Windows trace shows the signaling socket opens while the phone offer never reaches Windows. Each corresponding attempt has a server-side signal-socket HTTP 403, which occurs at Origin validation. The host socket later opens and waits. The machine has 21 cloudflared processes targeting local ports 5080 and 5090, including old processes from prior days. Old quick tunnel addresses can point to the new signaling service while the service accepts only the current signaling origin, so a saved old tunnel address is a plausible source of these 403s. The old diagnostic did not record an origin category, so this remains a hypothesis. 403 can have other explanations.

A Dart loopback check confirmed that the SDK sends the supplied Origin header once. A privacy-safe origin-category field has been added to signaling diagnostics. It records neither host names nor URLs. It requires a launcher restart to take effect. The local signaling build succeeded. Actual Android video and the five-minute acceptance test remain unverified.

## Confirmed stale-origin failure and repair

The browser page itself joins correctly: an isolated service and a real Chromium page completed `/join`, displayed the six-digit room code, approved, fetched ICE/ticket data, and opened the signaling WebSocket with HTTP 101.

The failing boundary is the signaling WebSocket Origin check when a temporary Quick Tunnel hostname changes. On this machine several old `trycloudflare.com` processes remained alive and still proxied to the same signaling listener. A page loaded from one of those old hostnames then opened a same-origin WebSocket and received HTTP 403 because the server accepted only the one configured `BrowserOrigin`. A raw handshake against the same listener reproduced the result: same-host Origin returned 401 (origin accepted, fake ticket rejected), while an old-host page Origin returned 403. This is the concrete reason a saved link or saved PC address can fail after a pilot restart even though `/health` and the HTTP APIs still answer.

Repair: the WebSocket origin check now accepts the request's own host (and `X-Forwarded-Host`) in addition to the configured browser origin and the desktop receiver origin. The room ticket still authenticates the socket. The CSP now also includes the current request host so a page served from a surviving old tunnel can open its own `wss` endpoint. The launcher also stops stale RemoteLink `cloudflared` processes before starting a new pilot, which prevents the ambiguous old hostnames in the first place. Flutter now treats any remote-session failure, including `WebSocketException` and TLS handshake errors, as a reason to try the saved LAN route instead of leaving the user without pointer control.

Verification on 20 November 2026: signaling release build with zero warnings; `WebRtcSignalingChecks.mjs` passed; real Chromium WebRTC media/control test passed with VP8, 27 packets and 13 frames; `RemoteRegistryChecks` passed all 33 checks; isolated raw WebSocket handshakes accepted same-host and old-host browser origins and rejected a different host and `Origin: null`.
