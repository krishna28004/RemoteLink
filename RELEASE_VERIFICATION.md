# Release verification

## Email delivery

The portal currently uses Brevo. A live request was rejected with HTTP 401
and `ip_blocked` from a shared Render outbound IP. Keep IP protection enabled.
Use the portal's private Render logs to identify the address reported by Brevo.
Render can rotate among its regional shared addresses. An individual address
may work temporarily and can be shared by other tenants. Do not authorize
unknown addresses or entire shared ranges without assessing that exposure.
A dedicated outbound IP or an approved alternative email provider needs
owner configuration. Never put API keys in Git or chat. After configuration,
request one code and verify the inbox and sign-in flow.

## Android and Windows signing

Verify the APK with Android SDK `apksigner verify --verbose --print-certs`.
The 4047 preview verifies with APK Signature Scheme v2. Updates require the
same application ID and signing identity as the installed version and a
higher version code. Keep the signing key and backups under owner control.
A valid APK signature alone does not guarantee Play Protect approval.

The Windows preview installer is unsigned. Obtain a trusted publisher signing
identity and sign and timestamp the installer and binaries through a protected
release process. Verify using `Get-AuthenticodeSignature` on a clean Windows PC.
Do not publish a self-signed certificate as a trusted publisher.

## Device acceptance

- On a clean Android device, install the approved APK; on an existing device,
  update without uninstalling and check saved pairing survives.
- Test Windows fresh install, upgrade, restart and revocation with a standard
  account. Test same Wi-Fi and phone cellular with PC Ethernet.
- Check pointer, keyboard, screen frames, reconnect and sleep/wake separately.
  Linux preview supports LAN control only; screen sharing is unverified.
- Record actual device versions, network, outcome and timing. A missing device
  is an untested case.

## Relay acceptance

On Windows with Edge installed, set `REMOTELINK_ICE_FILE` to a private local
JSON file containing an RTCIceServer array with authorized short-lived TURN
credentials. Run `node tests/WebRtcRelayChecks.mjs`. The test requires relay
candidates on both sides, a connected control channel and rendered video
frames. It uses two browser peers on one machine. Repeat on separate physical
networks for deployment acceptance. Do not commit the file or share credentials.
Metered usage and quota must be checked in the provider dashboard.

## Containers

The Container smoke tests workflow builds both images and runs the portal as
a non-root user. Review its actual GitHub Actions result before claiming a
container pass. This check uses no production credentials. Test a deployed
PostgreSQL backup and restore separately before changing production storage.

## Legal and licensing

Privacy and Terms remain preview notices. The owner must confirm the operator,
contact, actual providers, retention and applicable legal requirements before
public release. Choose a license explicitly before adding one. Until then,
the repository has no general permission grant for reuse. Review third-party
licenses and notices independently.
