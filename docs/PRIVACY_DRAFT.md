# RemoteLink privacy notice — DRAFT FOR LEGAL REVIEW

Status: draft only. Do not publish until the unresolved items at the end are decided and the deployed infrastructure is known.

RemoteLink is a remote-control application. This draft describes what the current code stores and transmits.

## What is stored

### On the Windows PC

- A P-256 installation identity in the per-user application data folder. The private key is protected with Windows DPAPI.
- Public keys and display identifiers for phones the owner approved.
- A managed LAN certificate authority and leaf certificate, protected with DPAPI.
- Local diagnostic JSONL files under `%LOCALAPPDATA%\RemoteLink`. They contain stage/category events, not keystrokes, screen contents, passwords, session tokens, or QR secrets.
- The configured signaling service address.

### On the Android phone

- The phone's P-256 private scalar in Android secure storage (`flutter_secure_storage`).
- Saved PC records: display name, origin, pinned CA certificate, remote PC identity/public key, and the phone identity used for that PC.
- No analytics or crash-reporting SDK is currently included.

### On the RemoteLink signaling service

- PC ID, PC public key, approved phone IDs/public keys, and revocation tombstones in the registry file.
- Presence, rooms, one-use invitations/tickets, and bearer sessions in memory. These are lost on restart.
- Operational logs may include request categories, timestamps, and source IP addresses if the hosting/proxy layer records them. The application is designed not to log keys, passwords, tokens, QR secrets, keystrokes, or screen contents.

## What is transmitted

- Pairing metadata and signed device challenges.
- WebRTC SDP/ICE signaling and short-lived TURN credentials.
- Encrypted WebRTC media/control where the WebRTC path is used.
- LAN HTTPS/WSS control where the local path is used.
- On the development Quick Tunnel path, TLS terminates at the tunnel edge. That path is not end-to-end protected and must not be used for sensitive input in a public release.

## Retention and deletion

- The signaling registry retains approved device public keys and revocation tombstones until the operator removes the PC record or service data.
- Sessions, rooms, presence, and invitations are short-lived/in-memory.
- Android “Forget” removes the local saved PC. Windows approved-device removal removes the local public key and asks the service to revoke it.
- There is currently no self-service account deletion portal, data-export endpoint, or automated server-side retention schedule. These are release blockers for a public service.

## Third parties

The current code can use Google STUN and, when configured, a coturn relay. A production deployment will also use a hosting provider, DNS/TLS provider, and possibly a TURN provider. The final policy must name them and link their privacy terms.

## Unresolved decisions for the owner

- Legal entity and privacy contact.
- Hosting regions and international transfer basis.
- Retention periods for registry tombstones, proxy logs, and backups.
- Whether crash reporting/analytics will be added and how consent/opt-out works.
- Whether the Quick Tunnel path will be disabled for consumer builds.
- Children's privacy, account model, and deletion verification.
