# Reconnect and control UI

## Design reference

The first implementation reference is [RemoteLink control concept](design/RemoteLink-control-concept.png). The Flutter screen uses a compact connection status, paired PC cards without raw addresses, a desktop preview area, touchpad and controls, and collapsed connection diagnostics.

Flutter builds a widget tree rather than a browser DOM. Keep the control screen composed from small widgets and keep the high-frequency touchpad input isolated from page state.

## Reconnection behavior

- A single saved PC is selected and connected automatically when the app opens.
- With multiple saved PCs, the last selected PC is restored. The user can switch PCs without scanning a QR again.
- Temporary connection failures retry automatically with capped backoff while the app is open, and the app retries when it returns to the foreground.
- A successful first pairing remains saved in Android secure storage; reconnection signs in with the saved device identity and does not create a new pairing invitation.
- Windows must be awake, signed in to the Windows user session, and running RemoteLink. A packaged first launch enables the tray's Start at sign-in setting by default; the owner can turn it off in the tray menu. Windows sign-in remains a local action.

## Current network limits

The Cloudflare Quick Tunnel used in the development pilot creates a temporary public hostname. It is not a permanent PC address. Restarting the PC also stops that tunnel; starting a new Quick Tunnel may produce a different hostname, which cannot be discovered from the phone's previously saved LAN pairing record. Automatic reconnect after a Windows restart on another network needs a stable RemoteLink signaling address and the tray's persistent PC presence service, or a stable named tunnel. The current development Quick Tunnel is not that deployment.

LAN reconnect can still work after reboot if the phone and PC are on the same Wi-Fi, the PC address and certificate remain valid, and the companion starts. DHCP address changes can require a fresh LAN discovery/pairing flow until discovery is implemented.

## Desktop preview

The phone can display a desktop stream only over the WebRTC session. The Windows owner must approve the request and select a screen/window in the Windows capture picker. The current HTTP/WebSocket tunnel carries controls but does not carry video. A blank preview on that transport is an unavailable capability, not a stream that will start by waiting.

## Wake behavior

The Android app currently has no configured Wake-on-LAN target, so Wake PC is disabled. This Windows host reports S3 sleep and hibernate support, but the available device-query command did not identify an armed wake-capable adapter; adapter inventory was blocked by Windows access denied. Wake from mobile data also needs an always-on LAN relay or supported router. A sleeping or shut-down PC cannot receive a normal cloud command. RemoteLink does not capture or relay a Windows account password; sign-in remains on the Windows secure sign-in screen.

## Verification status

The Windows tray and signaling service release builds passed. The input protocol, Windows device store, remote registry, and loopback companion health checks passed. Flutter is not installed or on PATH in the current workspace, and `adb devices` returned no attached phone. The Android changes therefore have not been analyzed or built here, and physical reconnection, wake, and screen-stream behavior remain unverified. No physical test is claimed by this note.
