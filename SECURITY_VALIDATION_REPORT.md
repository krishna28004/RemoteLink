# Security Validation Report

## Results

| Check | Status | Evidence / limitation |
|---|---|---|
| Android pairing-link validation | PASSED — automated test only | Tests require HTTPS, reject loopback and malformed links, validate invitation format, and require a CA for private IPv4 LAN hosts. |
| Android P-256 key and challenge signature format | PASSED — automated test only | Dart key/SPKI and fixed-width P1363 signature tests pass; .NET `ECDsa.VerifyData` verified a generated signature. |
| Android credential persistence | IMPLEMENTED; NOT TESTED on device | `flutter_secure_storage` protects the stored record using encrypted storage and Android Keystore-backed key wrapping. The app stores the P-256 private scalar inside that encrypted record; it is not a native non-exportable Android Keystore EC key. |
| Windows approved-device storage | PASSED — automated test only | `DeviceStore` uses DPAPI `CurrentUser`; automated tests cover storage/restart/revocation. A protected store exists on the current PC and the running companion initialized it. |
| Challenge freshness/replay/expiry | PASSED — automated test only | Device-store and remote-registry suites cover replay and expiry rejection. |
| Session authorization and duplicate lease | PASSED — automated test only | Authenticated HTTPS control and duplicate-lease rejection covered. |
| Certificate validation | PASSED for explicit test-CA client; NOT TESTED on handset | The running `/health` endpoint returned 200 when Dart trusted the exact public test CA. No certificate bypass was used. Default Windows roots alone returned `PartialChain`, as expected for this private test CA. |
| Approval required for first pairing | PASSED — automated test only | Pairing integration test covers approval. Current tray prompt not physically triggered. |
| Revocation termination and future rejection | PASSED — automated test only | Device-store and registry suites passed. Active physical Flutter session revocation is NOT TESTED. |
| Private key/secret exposure in QR or diagnostics | PASSED by code inspection only | QR contains invitation and public CA only; no secret values were reported. The current app’s diagnostic scope was not physically inspected. |

## Current authentication flow

First pairing requires the Windows-generated, short-lived invitation and explicit owner approval. After approval, Flutter registers a P-256 public key. The app stores its private scalar encrypted with `flutter_secure_storage`. Later, the PC issues a single-use challenge; the phone signs the `deviceId:nonce` transcript, receives a fresh session, obtains a one-use control ticket, and opens WSS.

For local HTTPS, the QR carries the public test CA. The Flutter HTTP client uses that root for the paired connection and still checks TLS chain and address. This is a private-LAN test certificate setup, not public PKI or production remote transport.

## Important limits

- Phone **Forget** removes local phone data; it does not revoke the PC’s approval. Revoke through the Windows tray to remove authorization at the source.
- The Android private key is protected at rest by encrypted secure storage; it is not hardware-bound as a non-exportable EC key.
- Public signaling/TURN endpoints are not deployed, so remote authorization and mobile-data sessions are not available.
- No physical handset tests have verified persistence, revocation, or TLS behavior in the shipped Android runtime.
