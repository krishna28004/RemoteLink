# RemoteLink

RemoteLink turns an Android phone into a wireless controller for a Windows PC. The project includes a Flutter Android app, a Windows tray companion, and a .NET signaling service.

> **Pre-release:** Local control has been used successfully. Cross-network reliability depends on the network and relay configuration. Desktop streaming and some controls remain in preview. Public signed installers and a Google Play release are not available yet.

## Features

- **Touchpad** with pointer movement, clicks, scrolling, and pinch-to-zoom
- **Keyboard** with text entry, modifiers, and navigation keys
- **Presentation mode** for PowerPoint slides and PDF navigation, with a laser pointer
- **Air Mouse** using phone motion and volume buttons for clicks
- **Bluetooth mouse** mode on compatible Android phones and Windows PCs
- **Saved PCs** and Windows-approved pairing
- **Optional desktop streaming** with Windows-side consent
- **Sleep PC** and an experimental local Wake-on-LAN option for compatible hardware

Bluetooth HID requires a compatible phone and Bluetooth pairing. Wake-on-LAN depends on the PC's network adapter, firmware, and local network. Remote WebRTC connections may fail on restrictive networks until a working TURN relay is configured and tested.

## Get started

For a supplied preview, follow the [first-time setup guide](docs/FIRST_TIME_SETUP.md).

1. Start RemoteLink on Windows and choose **Pair Device** from the tray menu.
2. Put the phone on the PC's home network for first pairing. Ethernet and Wi-Fi can share the same router.
3. Scan the Windows pairing QR in the Android app and approve the matching code on Windows.
4. Open the saved PC in **My PCs** for later sessions.

Both devices must be online for remote access. Keep the Windows PC awake and signed in. If remote access is unavailable, check [support and troubleshooting](docs/SUPPORT.md).

## Build from source

### Windows

Install the .NET 10 SDK and run the following from the repository root.

```powershell
git clone https://github.com/krishna28004/RemoteLink.git
cd RemoteLink
.\scripts\Build-Tray.ps1
& ".\artifacts\tray\Open RemoteLink.vbs"
```

The tray launcher starts the development build. The package is unsigned and intended for testing.

### Android

Install a compatible Flutter SDK and Android SDK. Run `flutter doctor` to check the toolchain, then from the repository root run

```powershell
cd android-app
flutter pub get
flutter build apk --debug --split-per-abi --target-platform android-arm64
```

The ARM64 preview is at `android-app/build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk`. It is debug-signed. Install it only on a compatible test phone. Updating an existing installation requires the same application ID and signing certificate.

## How it connects

Local control uses an authenticated connection to the Windows companion. Remote control uses the signaling service to establish a WebRTC session. A deployed TURN server can relay traffic when a direct path is unavailable. The Windows user approves pairing and chooses whether to share the screen.

## Repository map

| Path | Purpose |
| --- | --- |
| `android-app/` | Flutter Android controller |
| `windows-tray/` | Windows tray app and remote receiver |
| `windows-companion/` | Local control service and Windows input handling |
| `remote-signaling/` | Signaling and device registry service |
| `infra/remote/` | Example TURN configuration |
| `scripts/` | Development, build, and validation scripts |
| `tests/` | Protocol, pairing, and WebRTC checks |
| `docs/` | Setup, architecture, and support documentation |

## Development

- [System architecture](docs/SYSTEM_ARCHITECTURE.md)
- [First-time setup](docs/FIRST_TIME_SETUP.md)
- [Contributing](CONTRIBUTING.md)
- [Security reporting](SECURITY.md)

Run Flutter tests from `android-app` with `flutter test`. Run the Windows input checks from the repository root with

```powershell
dotnet run --project tests/ProtocolChecks -c Release
```

Report security issues privately as described in [SECURITY.md](SECURITY.md). No license has been selected for this project.
