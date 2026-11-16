param(
    [string]$Address = '192.168.1.3'
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$dotnet = Join-Path $env:USERPROFILE 'Documents\Codex\2026-11-15\wan\work\remotelink-sdk\dotnet.exe'
if (!(Test-Path -LiteralPath $dotnet)) { throw "The workspace .NET SDK was not found at $dotnet" }
if (!(Test-Path -LiteralPath $repository)) { throw "RemoteLink project folder was not found at $repository" }
if ($Address -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)') {
    throw 'Use the PC Wi-Fi private IPv4 address shown by ipconfig.'
}

$names = @('RemoteLink__Address', 'RemoteLink__AllowInsecureLan')
$previous = @{}
try {
    foreach ($name in $names) { $previous[$name] = [Environment]::GetEnvironmentVariable($name) }
    [Environment]::SetEnvironmentVariable('RemoteLink__Address', $Address)
    [Environment]::SetEnvironmentVariable('RemoteLink__AllowInsecureLan', 'true')
    Write-Host 'Temporary HTTP test: use only on your trusted home Wi-Fi. Pairing approval remains required.' -ForegroundColor Yellow
    Write-Host "On the phone, open: http://${Address}:5078/health"
    Write-Host 'If /health shows ready, type pair in this window and open the full pairing link on the phone.'
    Write-Host 'If Windows Firewall asks, allow Private networks only. Stop with Ctrl+C.'
    & $dotnet run --project (Join-Path $repository 'windows-companion')
    if ($LASTEXITCODE -ne 0) { throw "RemoteLink exited with code $LASTEXITCODE." }
}
finally {
    foreach ($name in $previous.Keys) { [Environment]::SetEnvironmentVariable($name, $previous[$name]) }
}