param(
    [string]$Dotnet = "$env:USERPROFILE\Documents\Codex\2026-11-15\wan\work\remotelink-sdk\dotnet.exe"
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$tray = Join-Path $repository 'artifacts\tray-tailscale-dev\RemoteLink.Tray.dll'
if (!(Test-Path -LiteralPath $tray -PathType Leaf)) {
    throw 'Build the developer tray first with scripts/Build-Tray.ps1 -Output artifacts/tray-tailscale-dev.'
}

$tailscale = (Get-Command tailscale.exe -ErrorAction SilentlyContinue).Source
if (!$tailscale) { $tailscale = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe' }
if (!(Test-Path -LiteralPath $tailscale -PathType Leaf)) {
    throw 'Install Tailscale on the laptop and phone and sign in to the same Tailscale network.'
}

$statusJson = & $tailscale status --json
if ($LASTEXITCODE -ne 0) { throw 'Could not read Tailscale status.' }
$status = $statusJson | ConvertFrom-Json
if ($status.BackendState -ne 'Running' -or !$status.Self.DNSName) {
    throw 'Open Tailscale on the laptop and sign in first.'
}
$dnsName = $status.Self.DNSName.TrimEnd('.')
if ($dnsName -notmatch '^[a-z0-9.-]+\.ts\.net$') {
    throw 'Tailscale did not report a valid .ts.net name. Check that MagicDNS is enabled.'
}

if (!(Test-Path -LiteralPath $Dotnet -PathType Leaf)) { throw "No .NET runtime at $Dotnet" }

# The argument list is quoted for Windows paths with spaces.
$settings = @{
    RemoteLink__TailscaleHost = $dnsName
    RemoteLink__TailscaleHttpsPort = '8443'
    RemoteLink__Port = '5080'
}
$previous = @{}
try {
    foreach ($name in $settings.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $settings[$name])
    }
    Start-Process -FilePath $Dotnet -ArgumentList ('"' + $tray + '"') -WindowStyle Hidden
}
finally {
    foreach ($name in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previous[$name])
    }
}
Write-Host "Use Pair Device from the RemoteLink tray. Your phone address begins with https://${dnsName}:8443/."
