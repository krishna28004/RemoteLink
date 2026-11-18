# First-time setup

## Current development pilot

The simplest current setup for the maintainer is the temporary Cloudflare Quick Tunnel. It requires no domain, cloud account, credit card, router configuration, or copied IP address. It is not a permanent RemoteLink service.

One-time Windows prerequisites:

1. Install the official Windows 64-bit `cloudflared` MSI from [Cloudflare Downloads](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/).
2. Install the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) so the development tray package can be built.
3. In the RemoteLink folder, double-click `scripts/Start-RemoteLinkPilot.cmd`. It locates the repository relative to itself, checks prerequisites, builds the tray package, and starts the tunnel. No `cd` or manually typed script path is needed.
4. Keep the setup window open, choose **Pair Device** from the Windows tray, scan its fresh QR in the Android app, and approve the matching phone request on Windows.
5. Turn off phone Wi-Fi and connect using mobile data.

If a prerequisite is missing, the setup opens its official download page and tells the user to install it and double-click the launcher again. The Cloudflare MSI and .NET SDK are developer-pilot prerequisites; this is not the final consumer installation experience.

## For ordinary users after product deployment

The intended consumer setup is:

1. Install the signed RemoteLink Windows installer.
2. Install RemoteLink from its official Android distribution page.
3. Select **Pair Device**, scan the Windows QR, and approve the phone once.
4. Select the saved PC and connect.

Users should not install a compiler or network connector, manage environment variables, create cloud resources, or paste URLs. To deliver that experience, the publisher must provide a stable HTTPS/WSS signaling endpoint, TURN service, signed Android release and Windows installer. The product does not yet meet that deployment milestone.

## Service configuration boundary

The temporary tunnel has no app secrets to enter. Production service secrets must remain on the service/Windows host as protected configuration or environment variables; never put them in the Android app, pairing QR, repository, or screenshots. No service has been deployed by this setup guide.

For tunnel behavior and safety limits, read the [Cloudflare pilot guide](CLOUDFLARE_QUICK_TUNNEL_PILOT.md). For current product gaps, read the [development roadmap](../NEXT_DEVELOPMENT_ROADMAP.md).
