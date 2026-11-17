# Local companion security review

## Controls checked

| Area | Current control | Evidence |
| --- | --- | --- |
| Transport | Private-IP HTTPS requires a valid PFX with matching IP or DNS SAN. HTTP LAN preview requires tray consent and does not support persistent device sign-in. | HTTPS and HTTP integration checks |
| Pairing | Random one-use invitation, two-minute expiry, local PC comparison and approval. | Pairing integration check |
| Device identity | Non-exportable browser P-256 private key; PC stores public key in a CurrentUser DPAPI file. Re-login uses signed one-use challenges. | Device store and HTTPS integration checks |
| Sessions | Eight-hour temporary session, one active controller, one-use 30-second WebSocket ticket, heartbeat, persistent manual pause and revocation. | Pairing and WebSocket integration check; pause/revoke state checks |
| Input | Typed allowlist with bounded values, rate and frame limits. No shell command route. Input is rejected on non-default Windows desktop. | Protocol and Windows input checks |
| Browser | Exact Origin and Host checks, no-store responses, strict CSP, HttpOnly session cookie with an in-memory fallback. | Integration check and code review |

## Remaining release gates

- Confirm the saved non-exportable key, reconnect, revoke, tray approval dialog, and sleep/wake behavior on a real Android phone and Windows desktop. Automated checks do not prove those UI paths.
- The development package uses a machine-specific .NET SDK launcher. A normal installer and clean-machine test are still needed.
- The tray and host are separate .NET processes. A temporary loopback run measured approximately 45 MiB and 50 MiB of working set respectively; optimize if release measurements require it.
- The temporary HTTP LAN preview is unencrypted. Keep it on trusted private Wi-Fi and never expose it through a public tunnel or relay.
- Internet relay, its authentication, end-to-end encryption, and file access have not been implemented. They remain blocked from release by a separate threat review.
