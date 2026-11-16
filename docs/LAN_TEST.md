# Test RemoteLink on a phone

## Quick connection diagnosis (temporary HTTP)

If the Android browser still fails after HTTPS pairing, this mode checks whether TLS is the cause without requiring certificate setup. It sends control traffic unencrypted, so use it only on a trusted private home Wi-Fi network and stop it after testing. Pairing approval is still required. From the RemoteLink project folder, run:

```powershell
.\scripts\Start-LanTest.ps1
```

The default address is `192.168.1.3`. If `ipconfig` shows a different Wi-Fi IPv4 address, run the script with that address, for example `.\scripts\Start-LanTest.ps1 -Address 192.168.1.25`. On the phone, open the printed `http://.../health` address; if it says `ready`, type `pair` in the PC window, open its full pairing link on the phone, compare the code, then type `approve CODE` on the PC. If the phone connects here, the problem is specifically in the HTTPS/TLS path; if it still fails, read the warning in the PC window and share it.

RemoteLink starts on PC loopback by default. The quick phone test uses the PC's private IPv4 address over HTTP; the separate certificate launcher uses HTTPS. Use the same Wi-Fi on both devices and a private network that permits connections between clients. The host currently uses an interactive PowerShell console for approvals.

The older certificate based launcher is now `scripts/Start-LanTest-Https.ps1`.

## Prepare the test certificate

If you have a certificate whose name or IPv4 address already matches, use that PFX. For a short-lived test certificate, run the helper below from the repo. Replace the sample IP with the Windows Wi-Fi IPv4 address printed by `ipconfig`. Choose a new directory and a strong password when prompted.

```powershell
$dotnet = "$env:USERPROFILE/Documents/Codex/2026-11-15/wan/work/remotelink-sdk/dotnet.exe"
& $dotnet run --project tools/LanCertificate -- 192.168.1.50 "$env:TEMP/RemoteLinkLan"
```

The helper writes two files and leaves system trust stores alone. Keep the PFX on Windows. Transfer only `remotelink-test-ca.cer` to your Android phone and install it as a user CA certificate through Android settings. Check that it came from this PC before trusting it. Remove the CA after testing. If your phone blocks user CAs or Chrome rejects the certificate, use a certificate trusted by the phone and stop at the certificate error until trust is resolved.

## Start the companion

In PowerShell, set the Wi-Fi address and run the host.

```powershell
$ip = '192.168.1.50'
$env:RemoteLink__Address = $ip
$env:RemoteLink__Hostname = $ip
$env:RemoteLink__Certificate = "$env:TEMP/RemoteLinkLan/remotelink-test-server.pfx"
$password = Read-Host 'PFX password' -AsSecureString
$env:RemoteLink__CertificatePassword = [pscredential]::new('RemoteLink', $password).GetNetworkCredential().Password
& $dotnet run --project windows-companion
```

If Windows requests firewall access, enable it for private networks. The companion prints its HTTPS address. First check `/health` on the phone. Type `pair` on the PC, open the printed full link on the phone, compare the code, then type `approve CODE` on the PC. Type `revoke` on the PC to remove approval. The session survives a temporary Wi-Fi interruption while the host is running. The session expires after eight hours or when the host restarts.

Test swiping, tapping, both clicks, two-finger scrolling and typing into Notepad. Temporarily turn Wi-Fi off and back on with the phone near the PC, then check for reconnect. Lock and unlock Windows and verify no input reaches the lock screen. Record hardware, Android version, browser and observed times. Stop the host with Ctrl+C and close the PowerShell window to clear its environment.

## Verification status

On this Windows PC the build, 22 protocol cases, five Win32 input mapping checks, and the loopback pairing and socket integration check passed. The integration check covered origin rejection, invitation replay, pending approval, duplicate sockets, heartbeat, reconnect, revocation, and serving the controller assets. The PC also connected to the companion at its private Wi-Fi address over HTTPS using the generated CA and matching IP identity. Android trust, gestures, typing into Windows, and real network interruption still require a phone test.
