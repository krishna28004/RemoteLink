# LAN certificate startup repair

## Cause

`windows-tray/Program.cs` automatically selected `RemoteLink-LAN-Test/remotelink-test-server.pfx`. `tools/LanCertificate/Program.cs` creates that temporary certificate for one private IP and gives it a six-day lifetime. A changed DHCP address or elapsed test period therefore prevented normal tray startup. Forgetting the saved PFX password could not repair an expired certificate or incorrect IP name.

The DPAPI-backed `windows-companion/LanTlsIdentity.cs` already existed and had a direct TLS unit/integration check, but it was not wired into the normal tray/companion startup path.

## Repair

Normal private-LAN startup now selects managed HTTPS. The companion persists its CA key in Windows CurrentUser DPAPI and issues a current leaf certificate for the selected private IP. The public CA is included in the pairing QR. A changed leaf/IP retains that managed CA, and no certificate password is requested. The tray no longer auto-selects obsolete test PFX files, and its obsolete password-reset menu was removed.

Explicit developer PFX configuration remains supported by the standalone companion when managed TLS is not enabled. Loopback tunnel operation and explicit HTTP preview retain their existing behavior. Private-address restrictions, certificate validation, pairing approval, signed authentication, and input authorization remain enabled.

## Trust migration

An Android record pinned to the old temporary test CA cannot securely accept a different CA automatically. Its CA private key was deliberately not exported by the old tool, so a renewed leaf under that old authority cannot be issued. A one-time fresh pairing QR/Windows approval may be necessary to pin the managed CA. No trusted-device registries, Android credentials, old certificates, or saved passwords are deleted by this repair. No system-wide Android CA installation is required by the Flutter QR trust flow.

## Validation

- Companion and tray Release builds passed.
- Existing device-store checks passed, including DPAPI persistence, challenge authentication, replay rejection, revocation, and managed TLS validation after an IP change.
- Added an optional real companion startup regression to DeviceStoreChecks: a temporary DPAPI identity, real private-interface HTTPS listener, obsolete PFX configuration, and a strict custom-root HTTPS health request. It never bypasses certificate-name or trust verification.
- The real companion startup regression passed. The test is included in Windows CI.
- The companion and tray were published and copied to `setup/Windows`. The running tray was restarted, and its real HTTPS health endpoint passed strict IP-name and persisted-CA validation.
- The Android app was not changed for this repair.
