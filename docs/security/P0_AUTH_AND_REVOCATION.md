# P0 authenticated readiness and authoritative revocation

Status: implemented locally on `hardening/p0-auth-revocation`; automated tests pass. Physical-device verification is still pending.

## 1. Authenticated Windows readiness (remote WebRTC)

The remote client previously treated any `{"v":1,"type":"ready"}` frame as authorization. It now requires the following sequence:

1. The Windows host sends a fresh 32-byte nonce and a P-256 signature over:
   `remotelink-host-v1\n<roomId>\n<approvalCode>\n<nonce>`
2. The phone verifies the signature with the Windows key pinned in the pairing QR.
3. The verification is bound to the current room, DTLS fingerprints, and the current challenge nonce.
4. The Windows host verifies the phone's signed proof and opens the input lease.
5. The Windows host sends `ready` with the same nonce.
6. Only then does the phone enter the authorized state and enable input.

A bare `ready`, a wrong key, a stale/replayed challenge, a wrong nonce, or a malformed frame fails closed. A new connection gets a new nonce and a new state machine. An old challenge cannot authorize a later session.

Implementation:

- `android-app/lib/core/host_proof.dart` — pure gate and P-256 verifier.
- `android-app/lib/core/remote_webrtc_client.dart` — mandatory gate before `_authorized`.
- `windows-tray/RemotePilotForm.cs` — sends the verified nonce in `ready`.
- `android-app/test/host_proof_test.dart` — 8 negative/positive tests.

Limitations:

- A new Android client fails closed against an older host that does not echo the nonce. This is intentional protocol skew behavior; update host and phone together.
- Physical Android testing is still required.

## 2. Authoritative phone revocation

The signaling registry is the source of truth. Revocation is persisted as a tombstone on the PC record, not merely a deletion of the current key.

Implemented:

- `DELETE /v1/devices/phone/{phoneId}` adds a durable tombstone, removes the key and session tokens, and is idempotent.
- `GET /v1/devices/pc/{pcId}/revocations` returns the owning PC's tombstoned phone IDs.
- `AuthorizePhone` rejects a tombstoned ID with `409 Conflict`, so the PC's 10-second trusted-phone sync cannot silently re-add it.
- `RemoteInbox.SyncTrustedPhonesAsync` fetches tombstones and removes those identities from both local device stores before syncing.
- `RoomTable.RevokePhone` cancels the matching signaling room and closes its sockets.
- `DELETE /v1/devices/pc/{pcId}` requires the operator provisioning secret, marks the PC revoked, clears its phone bindings and sessions, and cancels its rooms. The revoked PC cannot enroll again; the tombstone survives restart.
- `RemotePilotForm` polls the revocation list every 2 seconds while a remote lease is active.
- The input execution predicate checks `authorizationValid` for every command, not just at connection time.
- If the service cannot be reached, remote input fails closed after 30 seconds without a successful authoritative check. A pending input is blocked as soon as the flag clears.
- `Stop` releases the lease, disposes the presentation input, and closes the WebView, ending screen sharing.

Enforcement latency:

- Normal: 0–2 seconds (next poll) plus request latency.
- Network outage: at most 30 seconds of grace, then closed.
- Signaling room: removed synchronously by the revoke request.
- Future authentication: rejected immediately because the key and session are removed and the tombstone remains after restart.

Persistence tests:

- `RemoteRegistryChecks` covers revoke-before-connect, revoke-idempotence, re-add rejection, tombstone visibility, restart persistence, and 1-hour/24-hour identity persistence.
- `WebRtcSignalingChecks` covers revoke during an active room: both sockets close, the room returns 404, and the revoked phone token cannot request a new connection.

Limitations:

- PC revocation requires the operator provisioning secret; there is no end-user admin console or audit log yet.
- A phone can create a new identity and be approved again only through a new QR/owner approval; the old identity remains revoked.
- Physical tests for revoke during pointer, keyboard, and screen streaming remain required.

## 3. Deliberate fail-closed policy

- Remote control without a successful revocation check for more than 30 seconds stops.
- A 401/403/423 on any connection route is terminal; the Android app does not downgrade to LAN after an authorization failure.
- A malformed or unverified host proof is terminal for that peer.
- No password, token, QR secret, or key material is logged by these changes.
