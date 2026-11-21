# Project status

RemoteLink is an active pre-release product. The table separates the maintainer's and user's real-device observations from incomplete capabilities.

| Area | Status |
| --- | --- |
| Android pairing, saved PC, and Windows pointer, clicks, scrolling, and keyboard on the same Wi-Fi | Implemented; physically used by the maintainer |
| Presentation Mode and laser controls | Implemented; the user confirmed it works on Wi-Fi |
| Phone on mobile data controlling a PC on Wi-Fi | Worked in the user's setup through the temporary Quick Tunnel; address and availability depend on the pilot remaining online |
| Automatic reconnect after app or Windows restart | Improved for the running temporary pilot; not a permanent unattended cloud service |
| Desktop video | Prototype; end-to-end Android display and recovery are not yet verified |
| Sleep PC | Implemented in the control path; remote-session reliability still needs device testing |
| Wake PC | Not available; hardware and network support are not configured |
| Windows installer and Android public release | Not ready; installer and production signing are pending |
| Stable remote service and TURN | Not deployed |

## Release priorities

1. Complete live desktop-video validation on a physical Android phone, including reconnect and a sustained session.
2. Provide stable signaling and TURN infrastructure, then verify direct and relayed sessions across Wi-Fi and mobile networks.
3. Package Windows installation, updates, startup, and removal for ordinary users.
4. Prepare signed Android distribution and test saved-device recovery, revocation, and power behavior on supported hardware.

Passing builds and automated tests do not substitute for physical-device acceptance.
