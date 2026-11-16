# RemoteLink

RemoteLink is a local Wi-Fi controller for Windows. An Android browser acts as a touchpad and keyboard while a Windows companion receives input. The public release target includes QR pairing, laptop approval, and automatic reconnect.

The current milestone and its acceptance criteria are in [the roadmap](docs/PRODUCT_ROADMAP.md). See [MVP scope](docs/MVP_SCOPE.md) for the supported experience.

## Run the Windows companion

Install the .NET 10 SDK, then run from the repository root:

```powershell
dotnet run --project windows-companion
Invoke-RestMethod http://127.0.0.1:5078/health
```

The foundation listens on Windows loopback and exposes a health endpoint.

```powershell
./scripts/Smoke.ps1
```

The companion serves the controller at `http://127.0.0.1:5078/`. Type `pair` at the PC console, then compare the confirmation code before approving. For a phone connection, follow the [HTTPS LAN test guide](docs/LAN_TEST.md). If its control socket fails, the guide includes a temporary HTTP diagnostic launcher.

To run the parser and input mapping checks:

```powershell
dotnet run --project tests/ProtocolChecks
```

After building the companion, `node scripts/PairingCheck.mjs dotnet 5088 --web` checks pairing, the controller assets, and socket reconnection without sending live input.
