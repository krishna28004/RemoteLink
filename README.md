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

The companion has a protocol parser and Windows input adapter. The health endpoint does not accept remote input. To run the parser and input mapping checks:

```powershell
dotnet run --project tests/ProtocolChecks
```
