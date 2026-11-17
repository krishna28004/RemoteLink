# Windows companion implementation plan

## Implementation status

The tray, remembered-device authorization, startup toggle, bounded crash recovery, pause/resume, network-change handling, and local security gates are implemented locally. The code has build, protocol, DPAPI store, HTTP pairing, HTTPS device login/revocation, and crash-recovery checks. Real-phone testing of the tray, saved browser key, and sleep/wake behavior remains; see [the security review](SECURITY_AUDIT.md). These changes remain uncommitted at the user's request.

## Current architecture

The `windows-companion` ASP.NET Core process serves the phone controller and owns pairing, one active WebSocket, heartbeat, and Windows input. Pairing and session state are currently in memory. LAN testing uses an explicitly temporary HTTP mode. The PowerShell launcher supplies configuration and the console accepts `pair`, `approve`, `deny`, and `revoke`.

## Phase 1: tray utility

Build a separate Windows Forms tray process that owns the companion process. Keep the existing host and input code unchanged except for a small management protocol. The tray shows status, opens the controller, starts pairing, displays approval requests, disconnects and exits. It starts with the current LAN preview configuration and labels it as such. Approval remains a local PC action. Verify build, launch, pairing, and touchpad regression before committing.

## Phase 2: trusted devices

Replace the single volatile session with a per-device identity and revocable authorization record. Generate a non-exportable ECDSA private key in the browser after local approval and store it in IndexedDB. Store its public key and metadata on the PC in a DPAPI-protected per-user file. Require a signed one-use challenge for new sessions, only over HTTPS; the temporary HTTP LAN preview cannot safely remember devices. Show names and last-seen time in the tray. Add per-device revoke and reject revoked keys before issuing a control ticket. Verify restart, replay, impersonation, and revocation.

## Phase 3: startup

Offer opt-in launch at Windows user sign-in and a toggle to remove it. Run in the interactive user session, without elevation. Recover the child host after unexpected exit with bounded backoff and show an error if it repeatedly fails. Verify sign-out and sign-in, disable, and crash recovery.

## Phase 4: reconnect

Keep authorization independent of each WebSocket lease. Retain single-controller enforcement and heartbeats. Reconnect on sleep/wake and network change with bounded exponential backoff. A manual Disconnect pauses control until Resume. Verify network interruption, PC sleep, duplicate tabs, and revocation.

## Phase 5: security gate

Audit all HTTP routes, WebSocket upgrades, input validation, logging, and secret storage. Default to loopback or authenticated TLS. Keep the HTTP LAN preview explicitly temporary and never expose it to the internet. Require encrypted, authenticated transport before remote relay work. Verify negative cases and document remaining risks.
