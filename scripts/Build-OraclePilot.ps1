param(
    [string]$Dotnet = "$env:USERPROFILE\Documents\Codex\2026-11-15\wan\work\remotelink-sdk\dotnet.exe",
    [ValidateSet('linux-arm64', 'linux-x64')][string]$Runtime = 'linux-arm64',
    [string]$Output
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
if (!$Output) { $Output = Join-Path $repository "artifacts\oracle-$Runtime" }
if (!(Test-Path -LiteralPath $Dotnet)) { throw "No .NET SDK at $Dotnet" }
& $Dotnet publish (Join-Path $repository 'remote-signaling\RemoteLink.Signaling.csproj') `
    -c Release -r $Runtime --self-contained true -p:PublishSingleFile=true -o $Output
if ($LASTEXITCODE -ne 0) { throw 'Oracle pilot publish failed.' }
Write-Host "Ready for upload: $Output"
