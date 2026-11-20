# Changelog

## Unreleased

- Fixed the WebRTC pilot failing through a surviving old Quick Tunnel address: the signaling socket now accepts the request's own host as an origin, the CSP allows that host, and the launcher stops stale RemoteLink tunnel processes. The browser page was confirmed to join, show its room code, and open the signaling WebSocket; stale-host handshakes changed from HTTP 403 to 401 (ticket check only). Android now falls back to the saved LAN route after any remote WebRTC/signaling failure, and the tray preview is resizable and has a copy-link button.
- Android validation package is now `0.2.9+11`.
- The WebRTC pilot launcher now stops a previous RemoteLink tray, signaling service, controller tunnel and signal tunnel before starting. Re-running `Start RemoteLink.cmd` no longer fails with “Port 5090 is already in use”; it cleanly replaces the previous pilot. This also frees ports 5080/5090 when the launcher previously died without cleaning up.
- Added Android live desktop preview controls for authenticated RemoteLink WebRTC sessions, with Windows owner approval and OS display/window selection. The LAN and temporary HTTPS tunnel input transports do not carry video.
- Added receive-only Android video negotiation and bounded alternating offer/answer renegotiation in the signaling service. Physical video streaming still needs a real-device test.
- Added a one-click Windows development-pilot launcher that checks Cloudflare Tunnel and .NET 10 prerequisites, builds the tray package, and requires consent before starting the temporary public tunnel.
- Added a separate direct-WebRTC pilot launcher that runs the existing signaling service behind a second temporary Quick Tunnel, generates its provisioning key in a child process environment, and uses STUN without requiring an account or TURN server.
- Android validation package version is now `0.2.2+4`; an ARM64 split release APK is built locally. It is debug-key signed for validation and is not a public, publisher-signed release.
- Implemented Sleep PC over the authenticated local WebSocket/HTTPS paths and wired the same replay-protected request/response through the remote WebRTC controller and receiver. Both sleep paths still need physical verification; Wake-on-LAN remains unavailable.
- Added a temporary Cloudflare Quick Tunnel mode for the normal Windows tray. The companion remains loopback-bound, validates the configured temporary Cloudflare host and proxy headers, and keeps its existing pairing, one-use control ticket, and input authorization checks.
- Added a no-card cross-network pilot launcher and setup guide. The tunnel URL is temporary, and each new URL requires a fresh pairing QR.
- Added a desktop-preview panel alongside the touchpad and retained the corner PC power menu. Wake-on-LAN remains disabled until a supported route is configured.
- Built an arm64 release-optimized validation APK at `android-app/build/app/outputs/flutter-apk/app-release.apk` (67.4 MB). It is currently debug-key signed and is not a publishable release. The debug APK is 211.7 MiB.
- Added the staged security and implementation plan for sleep, wake, Windows sign-in boundaries, and WebRTC desktop sharing. See `docs/SCREEN_SHARING_AND_SETUP_STATUS.md` for current limits and setup status.

- Added the Flutter remote WebRTC session client, Windows authenticated presence/session path, and persistent peer negotiation. These require a deployed reachable signaling service for real cross-network verification; the user's observed mobile-data session is the separate temporary HTTP/WebSocket tunnel path.
- Recorded the user's physical LAN observation that pointer movement did not visibly stutter during the diagnostic capture. No pointer tuning change was made based on the elevated RTT tail alone.

- Added a Flutter native WebRTC remote session client that reuses the existing device challenge, online-PC request mailbox, room signaling, ICE credentials, peer fingerprint proof, and reliable/motion DataChannels. Saved-device connection now selects that route when the pairing QR contains remote identity metadata and falls back to LAN on service/network unavailability. Remote Android-to-Windows operation remains unverified pending Windows build and a reachable signaling/TURN service.

- Added Flutter pointer diagnostics for generated samples, submitted frames, relative-delta coalescing, dropped submissions, bounded heartbeat RTT, and 16 ms timer schedule delay. The diagnostics panel refreshes independently of the touchpad.
- Added backward-compatible Windows heartbeat telemetry for accepted input counts and the latest input-application duration. The change still needs a .NET SDK build and physical verification.
- Built Android ARM64 test package version `0.2.1+3` (24.1 MiB) for an in-place diagnostic update. It uses the local debug signing certificate and is not a public release package.
- No pointer sensitivity, transport frequency, or input protocol behavior was changed; a physical 60-second measurement is required before performance tuning.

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
- Removed the unused Oracle/DuckDNS deployment setup at the user's request. The temporary Cloudflare Quick Tunnel is the current no-card cross-network pilot path; nothing is deployed automatically.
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

## 0.2.10 development candidate

- Prefer certificate-pinned LAN for ordinary saved-PC control when a private IPv4 address is available. Preserve the saved public controller and native WebRTC routes.
- Bound transport attempts, close failed clients before switching, and cap automatic reconnect with jitter.
- Add a separate WebRTC connection action for Screen View and record connection timing in diagnostics.
- Restrict browser signaling to configured origins and retain the mandatory one-use ticket for native clients.
- Add a reproducible loopback staging check and product milestone documentation.
