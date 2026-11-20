$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$cloudflaredDownload = 'https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/'
$dotnetDownload = 'https://dotnet.microsoft.com/download/dotnet/10.0'

function Stop-WithGuidance([string]$message, [string]$url) {
    Write-Host ''
    Write-Host $message -ForegroundColor Yellow
    Write-Host "Official download: $url" -ForegroundColor Cyan
    try { Start-Process $url } catch { }
    [void](Read-Host 'Install it, close this window, then double-click Start-RemoteLinkWebRtcPilot.cmd')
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
        Stop-WithGuidance 'RemoteLink needs Cloudflare Tunnel for this temporary signaling pilot.' $cloudflaredDownload
    }
    $cloudflaredPath = $candidate
} else { $cloudflaredPath = $cloudflared.Source }

$dotnet = Get-Command dotnet.exe -ErrorAction SilentlyContinue
if (!$dotnet) { $dotnet = Get-Command dotnet -ErrorAction SilentlyContinue }
if (!$dotnet) { Stop-WithGuidance 'RemoteLink needs the .NET 10 SDK to build its local signaling service.' $dotnetDownload }
$sdkVersions = & $dotnet.Source --list-sdks
if ($LASTEXITCODE -ne 0 -or !($sdkVersions | Where-Object { $_ -match '^10\.' })) {
    Stop-WithGuidance 'This development pilot requires the .NET 10 SDK.' $dotnetDownload
}

if (Get-Process -Name 'RemoteLink.Tray' -ErrorAction SilentlyContinue) {
    Write-Host 'Exit RemoteLink from its tray menu before starting the WebRTC pilot.' -ForegroundColor Yellow
    [void](Read-Host 'Press Enter to close')
    exit 2
}
if (Get-NetTCPConnection -State Listen -LocalPort 5090 -ErrorAction SilentlyContinue) {
    throw 'Port 5090 is already in use. Close the existing signaling process before starting this pilot.'
}

$package = Join-Path $repository 'artifacts\signaling-webrtc-pilot'
$trayPackage = Join-Path $repository 'artifacts\tray-webrtc-pilot'
$signalingProject = Join-Path $repository 'remote-signaling\RemoteLink.Signaling.csproj'
$startControllerTunnel = Join-Path $PSScriptRoot 'Start-CloudflareQuickTunnel.ps1'
Write-Host 'Building the Windows tray and RemoteLink signaling service…' -ForegroundColor Cyan
& (Join-Path $PSScriptRoot 'Build-Tray.ps1') -Dotnet $dotnet.Source -Output $trayPackage
if ($LASTEXITCODE -ne 0) { throw 'Windows tray build failed.' }
& $dotnet.Source publish $signalingProject -c Release -p:NuGetAudit=false --ignore-failed-sources -o $package
if ($LASTEXITCODE -ne 0) { throw 'RemoteLink signaling build failed.' }

$stdout = Join-Path $env:TEMP ('remotelink-signal-tunnel-' + [guid]::NewGuid().ToString('N') + '.out.log')
$stderr = Join-Path $env:TEMP ('remotelink-signal-tunnel-' + [guid]::NewGuid().ToString('N') + '.err.log')
$signalTunnel = $null
$signalJob = $null
$savedOrigin = [Environment]::GetEnvironmentVariable('REMOTELINK_PILOT_ORIGIN', 'Process')
try {
    $signalTunnel = Start-Process -FilePath $cloudflaredPath `
        -ArgumentList @('tunnel', '--no-autoupdate', '--url', 'http://127.0.0.1:5090') `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr

    $deadline = [DateTimeOffset]::UtcNow.AddSeconds(45)
    $signalHost = $null
    while ([DateTimeOffset]::UtcNow -lt $deadline) {
        if ($signalTunnel.HasExited) {
            $details = @($stdout, $stderr) | Where-Object { Test-Path -LiteralPath $_ } |
                ForEach-Object { Get-Content -LiteralPath $_ -Raw }
            throw "cloudflared exited before creating the signaling tunnel. $($details -join [Environment]::NewLine)"
        }
        foreach ($log in @($stdout, $stderr)) {
            if (Test-Path -LiteralPath $log) {
                $contents = Get-Content -LiteralPath $log -Raw -ErrorAction SilentlyContinue
                if ([string]::IsNullOrWhiteSpace($contents)) { continue }
                $urlMatch = [regex]::Match(
                    $contents,
                    'https://([a-z0-9-]+\.trycloudflare\.com)',
                    [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
                )
                if ($urlMatch.Success -and $urlMatch.Groups[1].Success) {
                    $signalHost = $urlMatch.Groups[1].Value.ToLowerInvariant()
                    break
                }
            }
        }
        if ($signalHost) { break }
        Start-Sleep -Milliseconds 250
    }
    if (!$signalHost) { throw 'Cloudflare did not report a signaling URL within 45 seconds.' }
    $signalOrigin = "https://$signalHost"

    $secretBytes = New-Object byte[] 32
    $random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($secretBytes) } finally { $random.Dispose() }
    $provisionKey = [BitConverter]::ToString($secretBytes).Replace('-', '')
    [Array]::Clear($secretBytes, 0, $secretBytes.Length)

    $signalDll = Join-Path $package 'RemoteLink.Signaling.dll'
    $signalJob = Start-Job -ScriptBlock {
        param($dllPath, $origin, $key, $dotnetPath)
        $env:RemoteLink__ProvisionKey = $key
        $env:RemoteLink__BrowserOrigin = $origin
        $env:RemoteLink__SignalingPort = '5090'
        & $dotnetPath $dllPath
    } -ArgumentList @($signalDll, $signalOrigin, $provisionKey, $dotnet.Source)
    $provisionKey = $null

    $ready = $false
    $deadline = [DateTimeOffset]::UtcNow.AddSeconds(30)
    while ([DateTimeOffset]::UtcNow -lt $deadline) {
        if ($signalJob.State -in @('Failed', 'Stopped', 'Completed')) {
            throw 'The local signaling service exited before becoming ready. Check the .NET 10 installation and port 5090.'
        }
        try {
            $health = Invoke-RestMethod -Uri 'http://127.0.0.1:5090/health' -TimeoutSec 1
            if ($health.status -eq 'ready') { $ready = $true; break }
        } catch { }
        Start-Sleep -Milliseconds 400
    }
    if (!$ready) { throw 'The signaling service did not become ready on port 5090.' }

    $env:REMOTELINK_PILOT_ORIGIN = $signalOrigin
    Write-Host ''
    Write-Host 'Temporary RemoteLink WebRTC pilot is ready.' -ForegroundColor Green
    Write-Host "Signaling: $signalOrigin"
    Write-Host 'ICE mode: direct WebRTC with public STUN only; no TURN relay is configured.' -ForegroundColor Yellow
    Write-Host 'The second tunnel address and this PC must remain online. A restarted tunnel needs a fresh pairing QR.'
    Write-Host 'Starting the existing temporary controller tunnel now…'
    & $startControllerTunnel -TrayExecutable (Join-Path $trayPackage 'RemoteLink.Tray.exe') -CloudflaredPath $cloudflaredPath
}
finally {
    if ($signalJob) {
        Stop-Job $signalJob -ErrorAction SilentlyContinue
        Remove-Job $signalJob -Force -ErrorAction SilentlyContinue
    }
    if ($signalTunnel -and !$signalTunnel.HasExited) {
        Stop-Process -Id $signalTunnel.Id -Force -ErrorAction SilentlyContinue
    }
    [Environment]::SetEnvironmentVariable('REMOTELINK_PILOT_ORIGIN', $savedOrigin, 'Process')
    Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue
}
