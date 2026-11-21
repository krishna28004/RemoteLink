# Reliability acceptance

Status: INCOMPLETE. Physical one-hour/24-hour reconnect, actual Windows capture to Flutter video, cross-network video, and TURN-only operation have not been verified.

## Changes under test

- Recent-response health checks for both input transports.
- Bounded LAN HTTP waits; redirects disabled.
- Generation checks on asynchronous connection completion.
- Finite jittered reconnect attempts with saved identity retained.
- Signaling/media/control failure isolation.
- Renderer-first-frame proof for visible playback.
- Registry regression using simulated one-hour and twenty-four-hour gaps plus backend restart and revocation.

## Security

No changes to approved-device signature validation, DTLS fingerprint proof, Origin validation, TLS certificate validation, input lease checks, DPAPI/secure-storage protection, session lifetimes, or capture consent. Session credentials remain temporary. Network reachability does not grant authorization.

## Measurements and release gate

Physical discovery/authentication/input/first-frame/recovery timings: NOT MEASURED. Do not publish latency or smoothness claims from unit tests.

## Executed checks

- Flutter tests: PASSED — automated only, all 21 tests, including simulated stale control after one hour and twenty-four hours, identity, pairing links, control surface, presentation acknowledgements, and peer authentication.
- RemoteRegistryChecks: PASSED — automated only, including restart plus simulated one-hour/twenty-four-hour trust persistence, fresh signed sessions, rejection of old credentials and persistent revocation.
- WebRtcMediaChecks: PASSED — browser-generated RTP test only, VP8; 5 initial rendered frames, 13 total after stop/restart; connected peer and open control channel. This is not Windows capture or Flutter playback proof.
- WebRtcSignalingChecks: PASSED — isolated authenticated offer forwarding and SDP after an empty ICE candidate marker. The first attempt failed because its six-second startup window expired before the local service was available; the bounded thirty-second retry passed. The test window was updated.
- Targeted private-key/token pattern scan: zero matches; this is not a complete secret-scanner verdict.
- `git diff --check`: passed.
- Flutter analysis initially found three brace-style diagnostics; after correction, the final rerun PASSED with no issues. APK packaging is still pending at this report's commit.
- ADB inventory: no Android device connected. All physical tests in `STREAMING_TEST_MATRIX.md` remain NOT TESTED in this run.

A passing generated-video browser test proves media transport behavior only. A release requires the physical test matrix, stable service provisioning, TURN coverage where needed, and production signing/installers. No production deployment is included in this repair.
