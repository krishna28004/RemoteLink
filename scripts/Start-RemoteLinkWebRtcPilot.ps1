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

function Stop-RemoteLinkPilotProcesses {
    $stopped = 0
    # Never stop this launcher or any shell that invoked it. An old pilot can
    # be running from a parent PowerShell window whose command line mentions
    # this script; killing that parent would close the new launch immediately.
    $allProcesses = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $byId = @{}
    foreach ($item in $allProcesses) { $byId[[int]$item.ProcessId] = $item }
    $excluded = @([int]$PID)
    $parentId = [int]$byId[[int]$PID].ParentProcessId
    while ($parentId -and $excluded -notcontains $parentId) {
        $excluded += $parentId
        $parentId = [int]$byId[$parentId].ParentProcessId
    }
    $pilots = @($allProcesses | Where-Object {
        $_.Name -eq 'powershell.exe' -and
        $excluded -notcontains [int]$_.ProcessId -and
        $_.CommandLine -match 'Start-RemoteLinkWebRtcPilot\.ps1'
    })
    foreach ($process in $pilots) {
        Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue
        $stopped++
    }
    foreach ($process in @(Get-Process -Name 'RemoteLink.Tray' -ErrorAction SilentlyContinue)) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        $stopped++
    }
    $dotnets = @($allProcesses | Where-Object {
        $_.Name -eq 'dotnet.exe' -and $_.CommandLine -match 'RemoteLink\.(Signaling|Companion)\.dll'
    })
    foreach ($process in $dotnets) {
        Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue
        $stopped++
    }
    $tunnels = @($allProcesses | Where-Object {
        $_.Name -eq 'cloudflared.exe' -and
        $_.CommandLine -match '--url\s+http://127\.0\.0\.1:(5090|5080)(\s|$)'
    })
    foreach ($process in $tunnels) {
        Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue
        $stopped++
    }
    if ($stopped) {
        Write-Host "Stopped $stopped previous RemoteLink pilot process(es)." -ForegroundColor Yellow
    }
    for ($attempt = 0; $attempt -lt 25; $attempt++) {
        $busy = @(Get-NetTCPConnection -State Listen -LocalPort 5090,5080 -ErrorAction SilentlyContinue)
        if (!$busy.Count) { return }
        Start-Sleep -Milliseconds 200
    }
    $busy = @(Get-NetTCPConnection -State Listen -LocalPort 5090,5080 -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($busy.Count) {
        $owner = Get-Process -Id $busy[0].OwningProcess -ErrorAction SilentlyContinue
        $name = if ($owner) { "$($owner.ProcessName) (PID $($owner.Id))" } else { "PID $($busy[0].OwningProcess)" }
        throw "Port $($busy[0].LocalPort) is still in use by $name. Close that program and try again."
    }
}

# A previous pilot can survive a closed launcher window. Stop it instead of
# making the user hunt for the old signaling service or tray process.
Stop-RemoteLinkPilotProcesses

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
        # Required for authenticated Windows peers to create WebRTC rooms.
        $env:RemoteLink__EnableDesktopPilot = 'true'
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
            $health = Invoke-RestMethod -Uri "$signalOrigin/health" -TimeoutSec 3
            if ($health.status -eq 'ready') { $ready = $true; break }
        } catch { }
        Start-Sleep -Milliseconds 400
    }
    if (!$ready) { throw 'The public signaling service did not become reachable.' }

    $env:REMOTELINK_PILOT_ORIGIN = $signalOrigin
    Write-Host ''
    Write-Host 'Temporary RemoteLink WebRTC pilot is ready.' -ForegroundColor Green
    Write-Host "Signaling: $signalOrigin"
    if ($health.turnConfigured) {
        Write-Host 'Video mode: direct WebRTC with TURN fallback configured.'
    } else {
        Write-Host 'Video mode: direct WebRTC. Try both devices on the same Wi-Fi first; some mobile networks require a TURN relay.' -ForegroundColor Yellow
    }
    Write-Host 'The second tunnel address and this PC must remain online. A restarted tunnel needs a fresh pairing QR.'
    Write-Host 'Starting the existing temporary controller tunnel now…'
    & $startControllerTunnel -TrayExecutable (Join-Path $trayPackage 'RemoteLink.Tray.exe') -CloudflaredPath $cloudflaredPath -SignalingTunnel $signalTunnel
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
