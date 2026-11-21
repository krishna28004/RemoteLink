# Connection reliability audit

Baseline: `3a38f04` (following repository-maintenance commit `6b72710`). Existing work was committed before these repairs. Private runtime configuration and device identifiers are excluded from this report.

## Evidence

- `android-app/lib/main.dart` restores `TrustedPcStore`, selects the remembered PC, and calls `_connectTrusted`. Reconnect already signs a fresh challenge; the phone does not persist a room invitation as its identity.
- `android-app/lib/core/trusted_pc_store.dart` persists the trusted PC and phone signing identity through secure storage. Ordinary reconnect must not erase it.
- `windows-companion/Pairing.cs` issues eight-hour input sessions. `remote-signaling/DeviceRegistry.cs` issues twelve-hour credentials. `ConnectionMailbox.cs` requests expire in two minutes. `Program.cs` rooms begin with five-minute invitation windows and approved sessions are bounded to eight hours. There is no observed one-hour credential lifetime.
- LAN `connected` formerly meant only WebSocket.open. The WebRTC getter formerly meant authorized plus an open reliable DataChannel. Android can suspend timers/networking while these native states remain open. App resume consulted those getters and could incorrectly skip reconnect.
- LAN `_post` previously had no response/body deadlines. A resumed request could keep `_busy` set while waiting indefinitely.
- Main's status callback checked connection generations, but asynchronous success/error/finalization paths were not consistently guarded.
- Saved Quick Tunnel controller and signaling addresses change when their tunnels restart. Saved cryptographic trust cannot discover a replacement address by itself.

## Implemented

Both connected getters now require a recent authenticated ready/pong response. Resume can detect a stale link and perform fresh challenge authentication. LAN requests have deadlines and do not follow redirects. Connection completion paths check generation ownership. Retries use the existing finite, capped jitter policy; reopening or Refresh starts a new retry window without removing pairing.

Background lifecycle states cancel the UI reconnect timer. Resume can restart it; continuous background execution is not needed for trust persistence. Both transports now bound teardown operations and continue cleanup after an individual close failure, so a dead socket cannot indefinitely hold the new connection behind `previous.close()`.

## Limits

The exact cause of the user's physical one-hour failure has not been reproduced. Stale socket health is a confirmed code defect consistent with it; it is not proof of the user's observed cause. A stable deployed signaling endpoint, configured TURN, and verified Windows startup remain requirements for a consumer internet product. No service was deployed or security policy weakened.

See `RELIABILITY_ACCEPTANCE.md` for executed checks and physical acceptance gates.
