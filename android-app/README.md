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

**Current scope:** on the same network, the app can reconnect using the paired HTTPS address. For mobile data, an eligible saved pairing also needs verified PC identity and signaling details from Windows. The PC must be awake with RemoteLink running. Direct internet connections depend on the network. See [project status](../docs/PROJECT_STATUS.md) for relay and streaming verification.

## Build and check

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --split-per-abi --target-platform android-arm64
```

Use `build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk` on an ARM64 phone. An existing preview must have the same signing identity to upgrade in place. Release builds require a publisher key and follow the [release procedure](../docs/RELEASE.md).
