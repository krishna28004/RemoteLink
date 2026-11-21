# Contributing to RemoteLink

RemoteLink contains a Flutter/Dart Android app, a C#/.NET Windows companion and tray, and a .NET signaling service.

## Before opening a pull request

1. Create a short-lived branch from `main`, using `feature/...` or `fix/...`.
2. Keep changes focused and preserve existing pairing, authorization, input, and network behavior.
3. Add or update regression checks for behavior changes.
4. Run the checks relevant to your files.

For Android changes, from `android-app` run:

```sh
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build apk --release --split-per-abi --target-platform android-arm64
```

For Windows or signaling changes, from the repository root run:

```sh
dotnet build windows-companion/RemoteLink.Companion.csproj -c Release
dotnet build windows-tray/RemoteLink.Tray.csproj -c Release
dotnet build remote-signaling/RemoteLink.Signaling.csproj -c Release
dotnet run --project tests/ProtocolChecks/ProtocolChecks.csproj -c Release
dotnet run --project tests/DeviceStoreChecks/DeviceStoreChecks.csproj -c Release
dotnet run --project tests/RemoteRegistryChecks/RemoteRegistryChecks.csproj -c Release
dotnet run --project tests/PresentationChecks/PresentationChecks.csproj -c Release
```

Some integration behavior requires an interactive Windows desktop or physical Android device. Mark it untested when it cannot be exercised. A successful build does not prove physical-device behavior.

## Pull requests

Describe the user-visible changes, list exact checks and results, identify security and release impacts, and include screenshots for UI changes. Do not include secrets, pairing QR codes, private connection addresses, personal data, generated builds, or unrelated working-tree changes.

Use Conventional Commit prefixes where practical, such as `feat`, `fix`, `docs`, `test`, `build`, `ci`, and `chore`.
