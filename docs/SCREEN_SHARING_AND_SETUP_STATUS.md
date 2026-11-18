# Screen sharing and first-run setup status

## Current screen-share implementation

The connected controller now has a desktop preview panel and a **Request live screen** action. It is available only for the authenticated RemoteLink WebRTC client. The current LAN/WebSocket controller and temporary HTTPS tunnel do not carry video, so the action is disabled on those transports.

When requested, the Windows remote-pilot window is brought forward. The PC owner must select **Share this PC screen** and choose a display or window in the Windows picker. Audio capture is disabled. The phone receives the WebRTC video stream in its preview and can stop it. The PC owner can also stop the stream locally. Screen capture is denied if the approved control lease is not active, is expired, or has been paused.

The signaling service now permits the initial offer/answer plus subsequent alternating offers and answers so a video track can be added after control is connected. The room is still initially short-lived; after an authenticated session is approved, its signaling lifetime is bounded to eight hours to allow renegotiation during that session. The device session remains subject to its existing authorization and revocation behavior.

## Important limits

- This is a build-verified implementation, not yet physically verified screen video.
- The current validation APK is Android version `0.2.2+4`; the arm64 split APK is 36.5 MB and debug-key signed. It is suitable for a same-key validation update, not public release signing.
- ADB currently reports no attached Android device, so installation and on-device streaming could not be verified from this workstation.
- A real Android phone and the updated Windows remote-pilot package must be tested together.
- The phone must use the public RemoteLink WebRTC signaling configuration and supported ICE path. The currently demonstrated Quick Tunnel controller path is WebSocket input and does not itself provide video.
- A separate `Start-RemoteLinkWebRtcPilot.cmd` now prepares a temporary public signaling tunnel alongside the existing controller tunnel. It uses STUN-only direct ICE; it does not deploy a TURN relay or guarantee traversal through symmetric NAT/firewalls.
- Live desktop streaming is not implemented for the LAN fallback yet.
- The replay-protected sleep command is implemented in the local controller and wired into the authenticated WebRTC receiver and Android remote client. It still needs live LAN and remote-session sleep/resume tests; Wake-on-LAN is not configured.
- RemoteLink does not collect, store, transmit, or inject the Windows sign-in password.

## First-run environment setup

For a developer running the temporary WebRTC pilot, double-click `scripts/Start-RemoteLinkWebRtcPilot.cmd`. The launcher checks for the Cloudflare Tunnel connector and .NET 10 SDK, opens official download pages if missing, builds the Windows tray and signaling service, then starts the temporary signaling tunnel and the existing controller tunnel. No account, card, domain, or TURN secret is required. A random provisioning key stays in the local signaling child process environment.

This is not yet a consumer deployment. Ordinary users still need a signed Android release, a signed Windows installer, and a stable RemoteLink HTTPS/WSS signaling and TURN deployment. A temporary Quick Tunnel URL changes when restarted. Production secrets belong in server-side environment variables or protected host configuration.
