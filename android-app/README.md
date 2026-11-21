# Android app

RemoteLink's Android application is built with Flutter and Dart. It pairs with the Windows companion, stores approved PCs using Android secure storage, and provides touchpad, keyboard, and presentation controls.

## Build

From this directory:

```powershell
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build apk --release --split-per-abi --target-platform android-arm64
```

Build output is for development validation. Public distribution requires production signing and a managed release process. See [project status](../docs/PROJECT_STATUS.md) and [contribution checks](../CONTRIBUTING.md).
