# Communication protocol v1

The production transport is HTTPS and WSS. Use UTF-8 JSON with a 4 KiB maximum per complete message, including fragments. Reject invalid JSON, versions, fields, and invalid ranges before any input. Server closes repeated invalid traffic. Values below are starting budgets.

| Direction | Type or endpoint | Fields and behavior |
| --- | --- | --- |
| Phone → host | POST /api/v1/pair | JSON with a one-time invitation. Returns a confirmation code and sets a short-lived pending cookie. |
| Phone → host | POST /api/v1/pair/status | Checks the pending cookie. Reports pending, approved, or unavailable. Approval upgrades the credential only after local consent. |
| Phone → host | GET /api/v1/session | Returns 204 for an approved session and 401 when the phone needs pairing. |
| Phone → host | GET /ws/v1/control | Upgrade allowed with exact Origin and approved session cookie. Reject duplicate active socket. |
| Host → phone | ready | Protocol version and session limits. |
| Phone → host | move | Integer dx/dy from -512 to 512. Sum movement once per animation frame and discard stale work on disconnect. |
| Phone → host | click | left or right. Atomic down/up at the host. |
| Phone → host | scroll | Bounded signed integer x/y. Wheel conversion occurs at the host. |
| Phone → host | text | At most 256 UTF-16 code units of committed text. |
| Phone → host | key | Allowlisted key. Modifier shortcuts are a later milestone. |
| Phone → host → phone | ping / pong | Send the canonical `{"v":1,"type":"ping"}` message every five seconds and expect a pong. Timeout is 12 seconds. |
| Either | WebSocket close | Close ends the active connection. The approval remains until revoked, expired, or the host restarts. |
| Host → phone | error | `input-unavailable` means Windows did not accept the input. |

Wrap socket messages in an envelope with integer v and string type. Discard queued input on disconnect. Clicks and keys are sent as atomic press/release pairs. The host admits at most 120 messages and 30 discrete input events per one-second window. Begin retry backoff at 250 ms and double to at most four seconds, with jitter. Attempt promptly when the browser returns to the foreground. Auth rejection returns to pairing.
