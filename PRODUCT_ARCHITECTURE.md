# Product architecture

- Windows tray owns startup, device approval, connection status and revocation. The companion owns the bounded input protocol and invokes Windows input APIs on an interactive desktop. WebView2 handles the optional capture flow after the Windows owner selects a screen or window.
- Flutter owns QR scanning, saved-PC identity, route selection and controls. Approved sessions can use local HTTPS/WSS or WebRTC. The application tries a direct ICE candidate before a relay when TURN is available.
- The .NET signaling service owns device credentials, authenticated presence, pending connection requests and one-use room tickets. SDP and ICE travel over signaling. Ordinary WebRTC input stays on the peer connection. TURN forwards encrypted peer traffic when direct ICE cannot establish a route.

Keep existing module directories. Use the input protocol and authenticated session boundaries shared by the tray and companion for future presentation commands. Keep installer files and deployment manifests in dedicated directories when they are implemented. Retain the local route when a stable service is unavailable.
