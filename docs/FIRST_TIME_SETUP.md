# First-time setup

RemoteLink is a developer preview. Its temporary mobile-data pilot is not the final consumer installation experience.

## Same Wi-Fi

1. Start the RemoteLink tray on Windows.
2. In the tray menu, choose **Pair Device**.
3. In the Android app, scan the QR code and approve the request on Windows.
4. Later, reopen the app and select the saved PC. Pair again only if you deliberately change the PC address or revoke the phone.

## Temporary mobile-data pilot

The pilot exposes the local controller and signaling service through temporary Cloudflare Quick Tunnels. It requires an internet connection on both devices, an awake Windows PC, Cloudflare Tunnel (`cloudflared`), and the .NET 10 SDK. It does not need a domain, card, router port, or cloud account.

1. Install the official [Cloudflare Tunnel connector](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/) and the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) on Windows.
2. Open the repository's `setup` folder and double-click **Start RemoteLink.cmd**.
3. Leave the command window open while using the pilot. Wait for it to report that the tunnels are ready.
4. In the Windows tray, choose **Pair Device**, scan its current QR with the Android app, and approve the phone.
5. Select the saved PC. To verify mobile-data access, turn off Wi-Fi on the phone.

The tunnel addresses are temporary. If the pilot stops or Windows restarts, launch it again and pair with the new QR when the address changes. The direct WebRTC path uses STUN without TURN, so some networks will not allow a direct peer connection. The temporary controller tunnel can carry pointer and keyboard input; it does not carry desktop video.

## Presentation Mode

Connect the phone, open a PowerPoint presentation on Windows, then choose **Presentation Mode** from the phone app menu. Use the slide controls and laser pad while the slide show is open on the PC.

## For a normal product release

Users should not need a compiler or tunnel connector. A consumer release still needs a signed Windows installer, production-signed Android distribution, stable hosted signaling, and TURN relay service. These are not supplied by the temporary pilot.
