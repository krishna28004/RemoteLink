# Changelog

## Unreleased

- The native Flutter Android app now remembers approved PCs using encrypted Android secure storage, registers a persistent P-256 identity, signs fresh single-use login challenges, and reconnects from a saved-PC list without another QR. The new key/signature format was verified directly with .NET ECDSA. The current app reconnects to the saved LAN HTTPS address; public presence/routing remains incomplete.
- Increased the Windows Pair Device QR display to a 400-pixel zoomed image so the certificate-bearing pairing QR is not clipped on screen.
- Added all special keys already accepted by the Windows input validator to the Android keyboard, and removed the Flutter debug ribbon from the app screen.
- Fixed native Android LAN TLS pairing: the temporary Windows pairing QR now includes its public local CA certificate, and Android uses that certificate as the explicit trust anchor instead of relying on Android user-installed CAs that Dart `HttpClient` does not honor. TLS validation remains enabled and scoped to that client connection.
- Added optimized Android release-mode APK builds. The ABI-specific ARM64 test APK is 22.8 MiB, compared with the 168.49 MiB universal debug APK; release signing is still for development, not public distribution.
- Fixed Android rejecting valid Windows pairing QR codes: Windows invitations use 48 hexadecimal characters, and the Flutter parser now validates that exact token length.
- Added the initial native Flutter/Dart Android controller: invitation QR scanning, HTTPS invitation validation, approval polling, WSS control, touchpad, clicks, two-finger scrolling, and basic keyboard input. Flutter analysis and pairing-link unit tests pass; the Android debug APK builds. Saved-PC reconnect and persistent Android identity remain incomplete.
- The Windows Pair Device dialog now shows a locally generated QR code for its existing two-minute invitation, with the copyable link retained as a fallback. No pairing URL is sent to an external QR service.
- Phone diagnostics now reset timing and motion counters for each connection, label WebSocket heartbeat RTT separately from HTTPS request RTT, and report the WebSocket send-buffer peak. WebSocket heartbeat samples every two seconds with at most one ping outstanding.
- Route local WSS requests for both HTTP/1.1 GET and HTTP/2 CONNECT. The Android request reached the ASP.NET pipeline without an endpoint event, consistent with the former GET-only route missing CONNECT; the server now logs which method reached it. An isolated authenticated HTTP/2 handshake and ping test passes.
- Require both the approved browser session and a one-use ticket for local WSS input. Connection Details now retains the last WebSocket failure after HTTPS fallback starts and shows whether the upgrade and ready frame succeeded.
- Added a privacy-safe WebSocket handshake stage indicator to Windows Connection Details, so Android WSS failure can be separated from an endpoint rejection. Corrected clamped relative pointer movement to retain unsent displacement.
- Added an optional local connection diagnostics panel showing active transport, pointer sampling, coalescing, drops, queue depth, HTTP acknowledgements, round-trip timing and server processing timing. Congestion now reports failed click/key delivery instead of hiding it.
- The local Android controller now tries an authenticated HTTPS input channel when its secure WebSocket cannot connect. It shares the existing input parser, rate limits, and exclusive pairing lease. The tray shows when this fallback is connected; Android behavior still needs a real-phone test.
- Added phone-to-tray diagnostics that distinguish an HTTPS page failure from a WebSocket failure before the control endpoint.
- The tray now warns when an older RemoteLink instance already owns the single-instance lock, showing its running package path. Connection Details now shows the active package, controller address, status, and latest control event instead of generic advice alone.
- Added an installable Android home-screen shell to the local HTTPS controller. The existing P-256 phone identity can reconnect after reopening the app; a visible message now warns if the phone could not be saved.
- Prepared a zero-cost Oracle Always Free pilot with DuckDNS, Let's Encrypt, self-hosted coturn, environment-file secrets, and bandwidth/resource monitoring. Nothing is deployed.
- The normal Windows tray now keeps authenticated outbound PC presence and receives saved-phone connection requests. It opens a fresh WebRTC receiver room and checks the requesting phone's saved identity before input is enabled.
- Added a Remote Approved Devices tray action that stops an active remote session, removes the local trusted phone, and revokes its server registration when the service is reachable.
- Added a tray setting for the HTTPS RemoteLink service address so a developer build no longer requires an environment variable for normal startup.
- Added a static-only service worker to the HTTPS phone client so its control shell can be installed to the Android home screen; API responses and connection credentials are never cached by it.
- Added authenticated, short-lived connection requests for previously approved phones, with PC-specific delivery and phone-specific room retrieval. The phone client now remembers the verified PC and has a Connect entry point; Windows request handling is still being integrated.
- Retired canceled control leases immediately when an approved phone starts a new session, so an old browser connection cannot block the replacement session.
- Fixed the tray pairing window so it stays responsive while the phone requests approval. The approval prompt can now appear without closing the link window first.
- Added a durable RemoteLink public-key registry with DPAPI-backed Windows installation identity, browser-persisted phone identity, signed single-use authentication, PC presence heartbeats, server-side phone binding, and revocation. Remote pilot room creation now authenticates with the PC identity instead of a shared provisioning secret.
- The phone now authenticates its stored P-256 key to the PC registry and checks the PC online lease before enabling remote controls.
- Added a Remote Access (preview) action to the normal Windows tray so the WebRTC preview no longer needs a separate launch command.
- Added an opt-in Windows WebRTC receiver with a native input lease, persistent PC and phone identities, per-connection signed proof, and local approval and revocation.

- Added the browser prototype for the remote Android touchpad and a WebRTC movement channel that limits queued input. The LAN companion now shares the input parser and rate limits intended for the future Windows WebRTC receiver.

- Added single-use WebSocket signaling tickets, bounded offer, answer and ICE forwarding, and selected-path WebRTC statistics to the native remote prototype.

- Added an initial RemoteLink signaling service, WebRTC negotiation module and coturn configuration. Moved Tailscale into temporary developer tooling.

- Pair Device now opens the link above other windows or shows why pairing cannot start. The tray can start the temporary LAN preview explicitly when HTTPS setup is unavailable.

- Added a Windows tray preview with a RemoteLink icon that starts the existing companion, displays phone status and pairing approval, and provides Open, Pair, Disconnect, Resume, and Exit actions.
- Added a development package builder and hidden double-click launcher. The LAN preview remains explicitly unencrypted.
- Added per-phone public-key identities in a DPAPI-protected device store, one-use signed challenges, an approved-device list with per-device revocation, and automatic phone sign-in on HTTPS.
- The tray now saves the existing LAN certificate password with DPAPI after one entry so secure LAN mode can start without repeated password prompts.
- Added an opt-in Windows sign-in startup toggle, bounded host crash recovery, pause/resume controls, and network-change handling.
- Added certificate name and validity checks, explicit consent for unencrypted LAN preview, and a completed local security review.
