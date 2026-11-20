param(
    [string]$Dotnet = 'dotnet',
    [string]$Node = 'node'
)

$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    & $Dotnet build remote-signaling/RemoteLink.Signaling.csproj -c Release
    if ($LASTEXITCODE -ne 0) { throw 'Signaling build failed.' }
    & $Dotnet run --project tests/RemoteRegistryChecks -c Release
    if ($LASTEXITCODE -ne 0) { throw 'Registry checks failed.' }
    & $Node tests/WebRtcSignalingChecks.mjs
    if ($LASTEXITCODE -ne 0) { throw 'Loopback signaling checks failed.' }
}
finally { Pop-Location }
