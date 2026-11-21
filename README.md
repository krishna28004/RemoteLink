# RemoteLink

RemoteLink turns an approved Android phone into a controller for a Windows PC. The Android app is built with Flutter; the Windows tray, companion, and signaling service use .NET.

## Project status

RemoteLink is a pre-release project. Same-network mouse, click, scroll, and keyboard control are implemented. Presentation Mode is available and has been confirmed by the maintainer on Wi-Fi. Cross-network control has worked through a temporary Cloudflare Quick Tunnel in the maintainer's setup; it is a development path, not an always-on service. Live desktop video is still experimental and has not passed end-to-end phone validation.

There is no consumer Windows installer, stable hosted service, TURN relay, or production-signed Android release yet. See [current status and limitations](docs/PROJECT_STATUS.md) before evaluating feature readiness.

## Try the development pilot

Start with the [setup guide](docs/FIRST_TIME_SETUP.md). It explains the prerequisites and the temporary-network limitations. The Windows launcher and Android validation APK are not published as consumer installers in this repository.

## Documentation

- [User setup](docs/FIRST_TIME_SETUP.md)
- [Project status](docs/PROJECT_STATUS.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Development and contribution](CONTRIBUTING.md)
- [Security reporting](SECURITY.md)
- [Change history](CHANGELOG.md)

## Repository layout

- `android-app/` — Flutter Android application
- `windows-tray/` and `windows-companion/` — Windows tray and local control service
- `remote-signaling/` — signaling and device registry service
- `tests/` — protocol, authorization, registry, and presentation checks
- `scripts/` — build, pilot, and validation scripts
- `setup/` — a simple launcher and short setup notes

RemoteLink is not intended for critical systems or sensitive environments while it remains in pre-release development.
