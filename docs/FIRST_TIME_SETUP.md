# First-time setup

## Current development pilot

The current development setup uses temporary Cloudflare Quick Tunnels. It requires no domain, cloud account, credit card, router configuration, or copied IP address. It is not a permanent RemoteLink service.

One-time Windows prerequisites:

1. Install the official Windows 64-bit `cloudflared` MSI from [Cloudflare Downloads](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/).
2. Install the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) so the development tray and signaling service can be built.
3. In the RemoteLink folder, double-click `scripts/Start-RemoteLinkWebRtcPilot.cmd`. It checks prerequisites, builds the existing tray and signaling service, creates an ephemeral provisioning secret in a child-process environment, starts a temporary signaling tunnel plus the controller tunnel, then opens the Windows tray. No `cd` or manually typed script path is needed.
4. Keep the setup window open and the PC awake. Choose **Pair Device** from the Windows tray, scan its fresh QR in the Android app, and approve the phone on Windows. This one-time QR refresh saves the temporary signaling address with the paired PC.
5. Select the saved PC and connect. Turn off phone Wi-Fi to test from mobile data.

This WebRTC pilot uses public STUN for direct peer connections and has no TURN relay. Some NAT and firewall combinations will block the direct path; the separate temporary HTTP/WebSocket controller tunnel remains available. Both Quick Tunnel addresses change after restart, so pair again after starting a new pilot.

For HTTP/WebSocket-only mobile control, `scripts/Start-RemoteLinkPilot.cmd` remains available. That path does not carry screen video.

If a prerequisite is missing, the setup opens its official download page and tells the user to install it and double-click the launcher again. The Cloudflare MSI and .NET SDK are developer-pilot prerequisites; this is not the final consumer installation experience.

## For ordinary users after product deployment

The intended consumer setup is:

1. Install the signed RemoteLink Windows installer.
2. Install RemoteLink from its official Android distribution page.
3. Select **Pair Device**, scan the Windows QR, and approve the phone once.
4. Select the saved PC and connect.

Users should not install a compiler or network connector, manage environment variables, create cloud resources, or paste URLs. To deliver that experience, the publisher must provide a stable HTTPS/WSS signaling endpoint, TURN service, signed Android release and Windows installer. The product does not yet meet that deployment milestone.

## Service configuration boundary

The temporary pilot needs no secrets from you. It generates a random provisioning key in the local signaling process environment and does not put that key in the Android app, QR code, repository, or logs. Running the WebRTC launcher temporarily exposes the local signaling service through a public Quick Tunnel; stopping the launcher removes that endpoint. Production service secrets must remain in protected service configuration or environment variables.

For tunnel behavior and safety limits, read the [Cloudflare pilot guide](CLOUDFLARE_QUICK_TUNNEL_PILOT.md) and [screen-sharing/setup status](SCREEN_SHARING_AND_SETUP_STATUS.md). For current product gaps, read the [development roadmap](../NEXT_DEVELOPMENT_ROADMAP.md).
