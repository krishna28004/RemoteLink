$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$cloudflaredDownload = 'https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/'
$dotnetDownload = 'https://dotnet.microsoft.com/download/dotnet/10.0'

function Stop-WithGuidance([string]$message, [string]$url) {
    Write-Host ''
    Write-Host $message -ForegroundColor Yellow
    Write-Host "Official download: $url" -ForegroundColor Cyan
    try { Start-Process $url } catch { }
    Write-Host 'Install it, close this window, then double-click Start-RemoteLinkPilot.cmd again.'
    [void](Read-Host 'Press Enter to close')
    exit 1
}

$cloudflared = Get-Command cloudflared.exe -ErrorAction SilentlyContinue
if (!$cloudflared) {
    $candidate = @(
        (Join-Path $env:ProgramFiles 'cloudflared\cloudflared.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'cloudflared\cloudflared.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\cloudflared\cloudflared.exe')
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (!$candidate) {
        Stop-WithGuidance 'RemoteLink needs the Cloudflare Tunnel connector for this temporary mobile-data pilot.' $cloudflaredDownload
    }
}

$dotnet = Get-Command dotnet.exe -ErrorAction SilentlyContinue
if (!$dotnet) { $dotnet = Get-Command dotnet -ErrorAction SilentlyContinue }
if (!$dotnet) {
    Stop-WithGuidance 'RemoteLink needs the .NET 10 SDK to build this development package. The final consumer installer is not ready yet.' $dotnetDownload
}
$sdkVersions = & $dotnet.Source --list-sdks
if ($LASTEXITCODE -ne 0 -or !($sdkVersions | Where-Object { $_ -match '^10\.' })) {
    Stop-WithGuidance 'This RemoteLink build requires the .NET 10 SDK.' $dotnetDownload
}

if (Get-Process -Name 'RemoteLink.Tray' -ErrorAction SilentlyContinue) {
    Write-Host 'Exit the currently running RemoteLink tray from its icon, then start this setup again.' -ForegroundColor Yellow
    [void](Read-Host 'Press Enter to close')
    exit 2
}

$package = Join-Path $repository 'artifacts\tray-cloudflare'
$build = Join-Path $repository 'scripts\Build-Tray.ps1'
$start = Join-Path $repository 'scripts\Start-CloudflareQuickTunnel.ps1'
Write-Host 'Building the Windows tray package…' -ForegroundColor Cyan
& $build -Dotnet $dotnet.Source -Output $package
if ($LASTEXITCODE -ne 0) { throw 'RemoteLink could not build the Windows tray package.' }

Write-Host ''
Write-Host 'This starts a temporary public HTTPS address. Keep this PC awake and online.' -ForegroundColor Yellow
$choice = Read-Host 'Start the RemoteLink mobile-data pilot now? (Y/N)'
if ($choice -notmatch '^(y|yes)$') { Write-Host 'Setup is ready. Run this file again when you want to start the pilot.'; exit 0 }

& $start -TrayExecutable (Join-Path $package 'RemoteLink.Tray.exe')
if ($LASTEXITCODE -ne 0) { throw 'The RemoteLink tunnel pilot stopped with an error.' }
