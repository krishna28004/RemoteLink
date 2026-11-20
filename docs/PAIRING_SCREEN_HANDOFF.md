# Pairing and Desktop View correction — 2026-11-20

Source diagnosis: the QR registration path always completed on RemoteLinkLanClient even when the saved record included remote signaling credentials. Screen sharing is supported only by RemoteLinkRemoteClient. Thus successful fresh pairing could immediately display “WebRTC required”. Repeating the scan repeated the same path.

Correction: after successful registration and local connection, hand off automatically to the saved authenticated WebRTC connection. Existing remote timeout fallback remains available for pointer control. Updated the unavailable-video message to explain that pointer connectivity and video availability differ and suggest connection refresh.

No certificate checks or authorization checks were removed. Windows screen selection and approval remain required. No cloud service was deployed.

Physical verification is pending on the user's Android phone. Direct-only ICE without TURN can still fail across some networks. Temporary tunnel changes still require updated connection details. These infrastructure limitations are not fixed by this change.

Validation: Flutter analyze passed. All 8 existing Flutter tests passed. These are automated checks, not physical screen-stream verification.
Release build: 0.2.6+8 ARM64 APK succeeded; generated secure-storage plugin registration verified by Build-Android.ps1; copied to setup/RemoteLink Android.apk.

Follow-up: Windows screenshot identified HTTP room creation denial. Start-RemoteLinkWebRtcPilot.ps1 omitted RemoteLink__EnableDesktopPilot, whose service default is false. The launcher now explicitly enables this mode in its signaling child job. Authorization remains required.
Validation: launcher parsed without syntax errors. An isolated loopback instance of the built signaling service with desktop mode enabled passed fresh P-256 PC challenge authentication and authenticated room creation; anonymous room creation was rejected. Physical WebRTC video playback remains pending. No Android rebuild is required for this Windows startup configuration fix.

Second source defect: RemoteLinkRemoteClient.connect passed device.remotePcKey into _authenticatePhone's publicKey argument. DeviceRegistry.BeginPhone requires the authorized phone key. This caused HTTP 401 and pointer-only fallback before any WebRTC negotiation. Authentication now builds its request from TrustedPc.phoneChallengeBody, using phonePublicKey. The paired PC key remains used to verify the host proof. Regression tests distinguish both keys and reject a missing phone key. Fallback diagnostics now retain a bounded HTTP status or exception type, without URLs, IDs, credentials, or text input. Version 0.2.7+9.
Validation for 0.2.7: Flutter analysis passed; all 10 tests passed including the two key-selection regression tests; ARM64 release build and secure-storage plugin registration verification passed. Physical video test pending.

HTTP 401 follow-up: ConnectionMailbox.Create reused completed requests until their two-minute expiry. Their invitation may already have been consumed by /join, so a Refresh could replay it and receive HTTP 401. Create now reuses only pending requests and replaces completed requests on a new connection attempt. Added regression checks for fresh retry IDs and pending retry deduplication. Added bounded signaling-auth.jsonl containing only timestamp, endpoint category, and 401/403 status (no raw paths, IDs, headers, bodies or secrets).

Validation: signaling build passed with zero warnings/errors. RemoteRegistryChecks passed. Isolated real HTTP test passed PC authentication, phone authentication, presence, connection routing, room completion, join, ICE config and signaling ticket. Replaying a consumed invitation reproduced HTTP 401; a subsequent Connect returned a fresh request. These checks do not verify physical WebRTC or screen playback. The screenshot's generic HTTP 401 alone cannot identify its endpoint; new server logging is required if it persists.
