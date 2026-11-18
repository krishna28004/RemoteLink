# Remote connectivity

The intended user flow is to install RemoteLink on Windows, open a RemoteLink link in the phone browser, and approve that browser once from the tray. The paired phone should then reconnect over Wi-Fi or mobile data whenever the PC is awake and the companion is online. Tailscale is available for [developer testing](TAILSCALE_DEV_TEST.md).

## Implementation status

- `remote-signaling` implements temporary connection rooms with separate PC and phone credentials, a single-use invitation, a code the PC must confirm, and authenticated WebSocket signaling. After approval, each peer can request a single-use upgrade ticket and time-limited TURN credentials.
- A durable public-key registry now supports installation IDs, P-256 signed single-use PC and phone challenges, phone-to-PC authorization, revocation, and a 30-second online-presence lease. It stores public keys on disk and holds bearer sessions only in service memory. The pilot renews PC presence while its remote window is running.
- `remote-signaling/webrtc.mjs` provides offer, answer and trickle ICE. It supports a reliable channel for buttons and keys and an optional unordered pointer channel with a 100 ms packet lifetime and a send buffer limit. Congested or lost relative motion updates may be dropped. It also reports selected-path statistics and supports relay-only testing. Ending a signaling session closes the prototype peer.
- The LAN transport and Windows WebRTC pilot both use `ControlInputSession` with an approved lease and the Windows desktop guard. The remote pointer channel accepts movement only.
- `infra/remote/turnserver.conf.example` provides a coturn configuration with shared-secret authentication, allocation limits and a narrow relay port range. RemoteLink operators run and own the signaling endpoint, domain, certificates and TURN servers.

The signaling service serves the Android PWA. The opt-in Windows remote pilot creates a room and shows a fresh link. Bundled WebView2 code negotiates the peer, while the native form approves a phone and owns the input lease. The pilot stores a Windows P-256 key and installation ID using CurrentUser DPAPI and a browser P-256 key plus device ID in IndexedDB. Both authenticate to the service with fresh signed challenges; Windows binds an approved phone to its server record and can revoke it. The invitation pins the PC public key. First approval still requires typing the connection code on Windows.

The remote pilot still uses temporary signaling rooms, with a maximum lifetime of five minutes. Closing the window, losing the heartbeat, locking Windows, or revoking the phone stops input. The normal Windows tray continues to use the LAN path. The PWA authenticates its saved key and checks the PC presence before exposing controls, but it cannot yet enumerate saved PCs or request a new routed session without a fresh invite.

## Operator setup for development

For a quick, temporary mobile-data experiment that preserves the local controller, see [Cloudflare Quick Tunnel pilot](CLOUDFLARE_QUICK_TUNNEL_PILOT.md). This is only an outbound HTTPS/WSS path to the awake PC; it is not durable presence, WebRTC, or TURN.

1. Generate two separate random secrets, at least 32 characters each. Inject them into the signaling service as `RemoteLink__ProvisionKey` and `RemoteLink__TurnSecret`. Set `RemoteLink__TurnHost` to your TURN hostname. The provisioning key is for a developer or provisioning service only. Keep it out of installed apps and browser assets.
2. Run `dotnet run --project remote-signaling`. For off-host testing, use a trusted TLS edge on the same machine that forwards HTTPS and WebSocket upgrades to port 5090 on loopback. Set `RemoteLink__BrowserOrigin` to that exact HTTPS origin. Preserve Authorization and WebSocket subprotocol headers, and exclude both from logs along with request bodies. Serve the future browser client on the same HTTPS origin as signaling.
3. Configure coturn from the example with your relay address and trusted TLS certificate. Keep the generated config private. Open UDP and TCP 3478, TCP 5349 and UDP 49160–49259 on that host. Restrict relay egress from reaching private networks, instance metadata and local services at the firewall as well as in coturn. The signaling and coturn shared TURN secret must match.
4. Create a room using `POST /v1/rooms` with the operator credential. The phone redeems the invitation with `POST /v1/rooms/{id}/join` and receives a phone token and comparison code. The PC reads room state using its host token, compares the code with the phone and posts it to `/approve`. Each peer can then request `/ice` and `/signal-ticket` and connect to `/signal` using the WebRTC module. Keep all tokens out of query strings and logs.

See the [network migration plan](REMOTE_NETWORK_PLAN.md) for the audit, infrastructure budget and real-device release checks.

## Run the Windows remote pilot

1. Set `RemoteLink__EnableDesktopPilot=true` on the signaling service and configure its trusted HTTPS edge and TURN server. The service needs writable storage for its public device registry; set `RemoteLink__RegistryPath` to a persistent private data volume.
2. Build the Windows tray using `scripts/Build-Tray.ps1 -Output artifacts/tray-remote-pilot`. The PC needs the WebView2 Runtime. Exit the regular tray before starting the pilot.
3. In the Windows launch environment set `REMOTELINK_PILOT_ORIGIN` to the HTTPS origin, then use **Remote Access (preview)** from the normal tray. Alternatively, launch `dotnet artifacts/tray-remote-pilot/RemoteLink.Tray.dll --remote-pilot` using the same .NET installation that built the tray. The PC uses its installation key to authenticate and create its one-use invitation; there is no shared provisioning key in the Windows app.
4. Open the generated link on Android with Wi-Fi off. Compare the first code in the Windows dialog. If the phone is new, enter the longer code displayed on the phone into the Windows form and confirm it. Try moving the cursor, clicking, scrolling and typing. Close the form to end control, or use **Revoke connected phone** to remove its saved approval.
5. For a second run, set `REMOTELINK_PILOT_FORCE_TURN=1` before launching Windows to force the Windows peer onto TURN. Use the WebRTC candidate pair report to confirm the selected route.

## Production work remaining

1. Replace temporary invitation rooms with durable PC presence sockets and authenticated phone session requests routed to the selected PC; the five-minute room remains a pilot-only limitation.
2. Publish an authenticated Android PC picker backed by remembered registry records; only the saved device key should start a fresh session.
3. Integrate remote presence and connection management into normal tray startup and provide a first-run setup against an operator-hosted HTTPS/TURN service.
4. Recover on network change with ICE restart or fresh signaling credentials and bounded backoff.
4. Package and deploy the service, then verify pairing, remembered reconnect, revocation, mobile-data control and forced TURN on real devices.
