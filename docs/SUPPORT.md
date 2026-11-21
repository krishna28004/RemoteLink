# RemoteLink support and onboarding guide

Status: draft for the first external testers. Replace every `[support contact]` placeholder before publishing.

## Install on Windows

1. Install the signed RemoteLink Windows package when it is available.
2. Launch RemoteLink from the Start menu.
3. Allow private-network access if Windows Firewall asks; remote access uses outbound HTTPS/WSS and does not require an inbound public port.
4. Keep the tray running while you want the phone to connect.

Developer builds may still be a folder plus a launcher. Those are not consumer installers and must be labelled as non-release.

## Pair the phone

1. In the Windows tray, choose **Pair Device**.
2. On Android, tap **Scan** and scan the QR shown on the PC.
3. Compare the six-digit code shown on both devices.
4. Approve the phone on Windows.
5. Keep the phone and PC on the same network for the first test.

## Reconnect a saved PC

- Open the Android app and select the saved PC. A previously approved phone should reconnect without a new QR while the PC is awake, online, and authorized.
- If the signaling or tunnel address changed, the saved entry may fail. Pair again with the current QR. A permanent endpoint is required before “one-time setup after reboot” can be promised.
- If the PC is asleep or powered off, it cannot accept a connection. Wake-on-LAN is not implemented.
- If Windows was rebooted, start RemoteLink and wait for the tray to show that the companion is online.

## Screen view

1. Connect the phone.
2. Tap **Connect for screen view** if shown.
3. On Windows, click **Share this PC screen** and choose a display or window in the Windows picker.
4. The phone shows the stream after the first decoded frame arrives.
5. Click **Stop sharing** on Windows or stop the request on the phone.

A black or “waiting” screen usually means capture was not approved, WebView2 failed to start, or the network blocked the media path. Check the Windows receiver window and the phone's Connection details.

## Presentation mode

- Open Microsoft PowerPoint on Windows and start the slide show.
- On Android, open **Presentation mode**.
- Test Next/Previous, laser on/off, and the aiming pad.
- The current implementation is experimental: physical projector, mixed-DPI, multi-monitor, and some PowerPoint COM states are not fully verified.

## Troubleshooting

### “Approval was rejected”

The phone or PC identity is no longer authorized. Check **Approved Devices** on Windows. If the phone was revoked, it must be paired again as a new identity. The app will not silently fall back to LAN after an authorization failure.

### “Phone access was revoked”

The signaling service tombstoned the phone. The active session is stopped. Pair the phone again only if the owner intends to restore access.

### “Could not confirm phone authorization”

The Windows host could not reach the signaling service for 30 seconds. Remote input fails closed. Restore connectivity and reconnect.

### “Waiting for your PC”

The PC is offline, the signaling endpoint is unreachable, or the saved address is stale. Check the tray, the service health page, and the current QR address.

### QR is rejected

Use the current QR from the PC. Do not use an old screenshot or a link from another machine. The QR contains the current origin and pinned certificate/public key.

## Security reporting

Do not post exploit details in a public issue. Use the private reporting channel in `SECURITY.md` or contact `[security contact]`. Include the app version, Windows version, Android version, and a redacted diagnostic export.

## Known limitations

- One-time reconnect across a changing Quick Tunnel/address is not guaranteed.
- Mobile-data remote control depends on a reachable signaling service and, on restrictive networks, TURN.
- Quick Tunnel input is not end-to-end encrypted at the edge; consumer builds must use the WebRTC/DTLS path.
- Physical Android, projector, forced-TURN, and reboot tests are still required.
- No consumer installer, signed Android release, automatic update, crash reporting, or self-service account deletion exists yet.
- License and privacy terms are not final.

## Support contact

- Support: `[support contact]`
- Security: `[security contact]`
- Status page: `[status page]`
