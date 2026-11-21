# Reconnect architecture

Durable state: Windows DPAPI identity, Android secure-storage identity, and approved device bindings. Ephemeral state: challenges, service credentials, mailbox requests, rooms, signaling tickets, input leases, peer connections, and capture consent.

Existing flow: load saved PC → sign a fresh phone challenge → create a fresh connection request → Windows authenticated inbox creates a room → exchange SDP/ICE → verify signed peer proof bound to DTLS fingerprints → acquire authorized input lease. LAN fallback independently authenticates with the companion. Reconnect does not extend or reuse expired credentials.

`RemoteInbox.cs` already reauthenticates after network failures and refreshes presence. It renews twelve-hour service credentials after ten hours. It currently uses fixed retry/poll intervals; a persistent service socket and improved presence backoff remain further work.

The repair makes socket health depend on recent ready/pong responses. Android resume reuses trust and starts fresh authentication when control is stale. A new connection generation owns callbacks and asynchronous completion; older operations cannot publish a new Connected state. One UI-owned retry timer uses finite jittered delays. Manual Disconnect cancels retries while preserving saved identity.

Network unreachability is not proof that Windows is asleep, locked, or revoked. UI should report unavailable unless an authenticated source identifies the reason. Revocation and pause still reject input through the existing pipeline.

Production requirement: stable HTTPS service origin. Temporary Quick Tunnels remain development tools and cannot provide reboot-stable addressing. No arbitrary-origin migration, certificate bypass, or permanent bearer token is introduced.
