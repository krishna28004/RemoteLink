# RemoteLink architecture overview

## Current local controller

```mermaid
flowchart LR
  A[Android Chrome PWA] -->|HTTPS pairing and signed challenge| B[ASP.NET Core companion]
  A -->|WSS preferred; HTTPS POST fallback| B
  B --> C[Pairing lease and ControlInputSession]
  C --> D[Windows SendInput]
  E[WinForms tray] -->|starts, monitors, approves, revokes| B
```

The browser sends bounded **relative** pointer deltas. `ControlInputSession` validates each input event and applies rate limits. The Windows input layer blocks secure/locked desktop injection. WSS and HTTPS fallback share the pairing lease. The local companion binds to a private LAN address; it is not the public internet service.

## Remote prototype

```mermaid
flowchart LR
  P[Android PWA; future Flutter app] <-->|HTTPS and WSS signaling| S[RemoteLink signaling service]
  W[Windows tray remote inbox] <-->|outbound auth and presence| S
  P <-->|WebRTC direct or TURN relay| R[Windows WebView2 receiver]
  R --> I[Validated Windows input lease]
  T[coturn template] -. relay candidate .- P
  T -. relay candidate .- R
```

`remote-signaling` provides challenge-response identities, approved phone registry, presence, routed connection requests, temporary rooms, SDP/ICE exchange and short-lived TURN credentials. `RemoteInbox` polls from the normal tray. `RemotePilotForm` hosts a WebView2 receiver that forwards an ordered control channel and unordered movement channel to the existing Windows parser and input guard. This path is not deployed or phone-tested end to end.

## Technology decisions

- Windows: C#/.NET 10, WinForms tray, ASP.NET Core local companion, DPAPI, `SendInput`, and WebView2 for the remote WebRTC receiver.
- Current Android client: HTML/CSS/JavaScript PWA, Service Worker, IndexedDB and browser WebCrypto.
- Planned Android client: Flutter and Dart, using existing protocols and backend; Android Keystore through a maintained secure-storage integration. No Kotlin application UI.
- Server: ASP.NET Core signaling. A temporary Cloudflare Quick Tunnel can expose the loopback LAN controller for a pilot; stable public signaling/presence and production TURN remain future work.

Security boundaries: only an approved local session may acquire an input lease; remote signaling tickets are short lived and cannot by themselves authorize input. No public Windows input endpoint is planned. Live credentials belong in protected local storage or server environment, not in the PWA or Flutter assets.
