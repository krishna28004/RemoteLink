# Data flow

1. At the PC, the owner opens a time-limited pairing window. The companion displays its HTTPS URL and QR invitation.
2. The phone validates the host certificate, then loads the controller from the same origin. It exchanges the invitation for a temporary pending proof.
3. Windows displays the device label and confirmation. Approval lets the phone obtain the scoped session cookie.
4. The phone opens the socket. The host checks session, origin, lock state and message boundaries before delivering a movement, click, scroll, key or text event.
5. On disconnect, queued events are discarded and any held state is released. A still-approved browser reuses its cookie with a new socket.
6. Revocation closes the active socket and invalidates future resume attempts.

Text and pointer data remain in memory. The only persistent state in the planned MVP is host configuration, pairing records and limited diagnostic metadata.
