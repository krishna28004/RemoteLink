# Developer test over Tailscale

This temporary test uses [Tailscale Serve](https://tailscale.com/docs/reference/tailscale-cli/serve) to give a developer build a private HTTPS address. Use it to check the existing browser controller across networks during development.

1. Install Tailscale on Windows and your phone. Sign in to the same Tailscale network on both. Enable HTTPS if Tailscale prompts you.
2. On the laptop, exit the current RemoteLink app using the tray icon. Open PowerShell in the RemoteLink repository and build and launch the developer tray:

   ```powershell
   .\scripts\Build-Tray.ps1 -Output artifacts/tray-tailscale-dev
   & "$env:ProgramFiles\Tailscale\tailscale.exe" serve --bg --https=8443 http://127.0.0.1:5080
   .\scripts\Start-TailscaleDev.ps1
   ```

   Use port 8443 for RemoteLink only. If another service already uses it, leave that configuration in place and resolve the port conflict before running the command. Use Serve for private access within Tailscale.

3. Turn off Wi-Fi on the phone and leave mobile data and Tailscale on. On Windows, choose **Pair Device** from the RemoteLink tray. Open the new `https://…ts.net:8443/` link in the phone browser and approve the code on the laptop.
4. Once the phone says **Connected**, move the cursor with the touchpad. Open Notepad on Windows to check typing.

To stop the Tailscale route, run `tailscale serve --https=8443 off` on Windows. To return to Wi-Fi mode, exit the tray and launch the regular build.
