# Communication protocol v1

The production transport is HTTPS and WSS. Use UTF-8 JSON with a 4 KiB maximum per complete message, including fragments. Reject invalid JSON, versions, fields, and invalid ranges before any input. Server closes repeated invalid traffic. Values below are starting budgets.

| Direction | Type or endpoint | Fields and behavior |
| --- | --- | --- |
| Phone → host | POST /api/v1/pair | One-time invitation and bounded display label. Returns pending ID and short-lived proof. |
| Phone → host | GET /api/v1/pair/status | Pending proof in a secure cookie. Reports pending, approved, denied or expired. Approval upgrades the credential only after local consent. |
| Phone → host | GET /ws/v1/control | Upgrade allowed with exact Origin and approved session cookie. Reject duplicate active socket. |
| Host → phone | ready | Protocol version and session limits. |
| Phone → host | move | Integer dx/dy from -512 to 512. Sum movement once per animation frame and discard stale work on disconnect. |
| Phone → host | click | left or right. Atomic down/up at the host. |
| Phone → host | scroll | Bounded signed integer x/y. Wheel conversion occurs at the host. |
| Phone → host | text | At most 256 UTF-16 code units of committed text. |
| Phone → host | key | Allowlisted key and optional allowlisted modifiers. Modifier press and release live in one host operation. |
| Either | ping / pong | Echo correlation ID. Start with 5 s heartbeat, 12 s timeout. |
| Either | disconnect | Reason enum: requested, revoked, expired, timeout or replaced. |
| Host → phone | error | Stable code and whether reconnect may help. |

Wrap socket messages in an envelope with integer v and string type. Never replay input after reconnect. Release input state on close or failure. Cap pointer traffic around 90 messages/s and clicks/keys around 30/s, then adjust from measured behavior. Wait 250 ms initially after a dropped session, double with jitter to at most 4 s, and attempt immediately when the page becomes visible. Auth rejection returns to pairing.
