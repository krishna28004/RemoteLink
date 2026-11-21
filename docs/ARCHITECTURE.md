# Architecture

RemoteLink consists of a Flutter Android client, a Windows tray and companion, and an ASP.NET Core signaling service.

```text
Android app ── HTTPS/WSS ── Windows companion ── validated input ── Windows desktop
     │
     └── authenticated signaling ── WebRTC ── Windows receiver
                                      └── TURN relay when deployed
```

Pairing creates an approved phone identity after the Windows owner confirms the request. Later sessions use the saved identity and fresh authentication. Windows validates control messages through the same authorized input path; the companion does not expose a general-purpose command or shell interface.

The local HTTPS/WSS path supports touchpad and keyboard control. The temporary Quick Tunnel pilot carries that controller path across networks while Windows and its launcher remain online. It is not the production signaling service. WebRTC is the intended path for remote sessions and live video; the desktop-video path remains experimental and lacks physical end-to-end acceptance.

Windows uses C#/.NET, DPAPI-protected installation credentials, and native input APIs. Android uses Flutter/Dart and secure device storage. The signaling service routes authenticated session messages and does not receive desktop video content.
