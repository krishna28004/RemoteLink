# Temporary cross-network pilot with Cloudflare Quick Tunnel

This pilot makes the existing Windows LAN controller reachable from a phone on mobile data without a VPS, router port-forwarding, or a credit card. `cloudflared` makes an outbound tunnel; the Windows companion remains bound to `127.0.0.1`. Cloudflare terminates public HTTPS and forwards only to that local loopback listener.

This is a development test path, not RemoteLink's production remote-presence service. The Quick Tunnel hostname is temporary and changes on restart. Keep the PC awake and connected. Pairing remains short-lived and requires approval on Windows. The existing pairing/session checks, one-use WebSocket ticket, input validation, rate limits, active input lease, and lock-screen restriction remain in effect.

## First-time setup

1. Download and install the Windows 64-bit MSI from [Cloudflare's official downloads page](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/). Close and reopen PowerShell after installation.
2. Install the .NET 10 SDK if needed. In the RemoteLink folder, double-click `scripts/Start-RemoteLinkPilot.cmd`. This guided launcher locates the project for you, checks both prerequisites, builds the tray/companion, and starts the temporary tunnel. You do not need to type a `cd` command or know the script path.

For manual developer builds, publish the tray and companion from the RemoteLink repository root:

   ```powershell
   .\scripts\Build-Tray.ps1 -Output artifacts\tray-cloudflare
   ```

## Start the pilot

1. Exit any already-running RemoteLink tray instance.
2. From the RemoteLink repository root, run:

   ```powershell
   .\scripts\Start-CloudflareQuickTunnel.ps1
   ```
3. Keep that PowerShell window open. It prints the temporary public HTTPS address. The tray should show **Cloudflare tunnel ready**.
4. Right-click the RemoteLink tray icon, choose **Pair Device**, and scan the new QR with the Flutter Android app. Approve the matching code on Windows.
5. Turn phone Wi-Fi off, leave mobile data on, and connect. Confirm mouse movement, click, scroll and keyboard input on the actual PC.
6. To stop, press Ctrl+C in the tunnel window, then choose **Exit** from the RemoteLink tray menu.

## Boundaries

- The PC must stay awake, online, and running the tray and `cloudflared`. This cannot wake a sleeping PC.
- The `trycloudflare.com` URL is temporary. A new tunnel requires a fresh pairing QR for this pilot; it does not provide stable remembered-PC routing.
- This routes the existing HTTPS/WebSocket control endpoint through Cloudflare. It is not a TURN relay and does not prove direct WebRTC or forced-TURN connectivity.
- Do not share the tunnel address or pairing QR. The phone still needs Windows approval, but the public URL exposes the controller page and health endpoint while the tunnel is active.
- Stop the tunnel when the test ends. Never change Kestrel to listen on `0.0.0.0` for this setup.
- Cloudflare Quick Tunnels are temporary testing tunnels without a service-level guarantee. For a stable hostname, a named tunnel and a domain managed by Cloudflare are needed; for robust WebRTC, configure and verify TURN separately.

## Troubleshooting

- If the script says `cloudflared` is missing, install it from Cloudflare's official downloads page and reopen PowerShell. If it installed outside `PATH`, pass its full path with `-CloudflaredPath`.
- If it says the tray package is missing, build with the command above.
- If the phone can open `/health` but cannot control, check the Windows tray's **Connection Details**. The app requires the exact URL from the fresh pairing QR.
- If the PC has no active internet route or Cloudflare is blocked by its network, the tunnel will not start. Use a different internet connection or return to same-Wi-Fi LAN control.
