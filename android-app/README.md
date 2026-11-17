# RemoteLink for Android

RemoteLink is a native Flutter/Dart Android controller for the existing
RemoteLink Windows companion. The PWA remains available as a separate fallback.

## First pairing and future connections

1. Start RemoteLink on Windows and choose **Pair Device**.
2. In the Android app, scan the temporary QR and approve the displayed code on
   Windows.
3. The app registers a P-256 phone identity with the companion and stores the
   private credential using Android secure storage, encrypted with an
   Android-Keystore-protected key.
4. Later, select the saved PC in **My PCs**. The app signs a fresh, single-use
   challenge and requests a new control session without another invitation.

The local pairing QR carries the public CA certificate for the test LAN
endpoint. The app pins that CA for the paired address and continues validating
the certificate chain and address. Permanent credentials are not embedded in
the QR.

**Current scope:** saved-PC reconnect uses the paired HTTPS address. The app is
not yet integrated with production PC presence or remote session routing, so
this build does not provide mobile-data or different-network access. The PC
must be awake and the Windows companion running.

## Build and check

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

Use `build\app\outputs\flutter-apk\app-arm64-v8a-release.apk` for most modern
Android phones. This development build is signed with the local Android debug
key; a public release needs a managed release key and installer/update path.
