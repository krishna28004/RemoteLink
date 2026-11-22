param(
    [string]$TrayExecutable = (Join-Path (Split-Path -Parent $PSScriptRoot) 'artifacts\tray-cloudflare\RemoteLink.Tray.exe'),
    [string]$CloudflaredPath,
    [System.Diagnostics.Process]$SignalingTunnel
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$cloudflaredCommand = if (!$CloudflaredPath) { Get-Command cloudflared.exe -ErrorAction SilentlyContinue }
if ($CloudflaredPath) {
    $cloudflaredPath = [IO.Path]::GetFullPath($CloudflaredPath)
} elseif (!$cloudflaredCommand) {
    $possiblePaths = @(
        (Join-Path $env:ProgramFiles 'cloudflared\cloudflared.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'cloudflared\cloudflared.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\cloudflared\cloudflared.exe')
    )
    $cloudflaredPath = $possiblePaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
} else {
    $cloudflaredPath = $cloudflaredCommand.Source
}
if (!$cloudflaredPath -or !(Test-Path -LiteralPath $cloudflaredPath -PathType Leaf)) {
    throw 'Cloudflare Tunnel is not installed. Install the Windows 64-bit MSI from https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/ and reopen PowerShell. If it installs outside PATH, run this script with -CloudflaredPath "C:\path\to\cloudflared.exe".'
}

$TrayExecutable = [IO.Path]::GetFullPath($TrayExecutable)
if (!(Test-Path -LiteralPath $TrayExecutable -PathType Leaf)) {
    throw "The RemoteLink tray package is missing: $TrayExecutable`nBuild it with: .\scripts\Build-Tray.ps1 -Output artifacts\tray-cloudflare"
}
if (!(Test-Path -LiteralPath (Join-Path (Split-Path -Parent $TrayExecutable) 'companion\RemoteLink.Companion.dll'))) {
    throw 'The selected tray package has no bundled Windows companion. Rebuild that package before starting the tunnel.'
}
$existingTray = @(Get-Process -Name 'RemoteLink.Tray' -ErrorAction SilentlyContinue)
if ($existingTray.Count) {
    Write-Host 'Stopping the previous RemoteLink tray before opening the tunnel…' -ForegroundColor Yellow
    foreach ($process in $existingTray) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 500
}
$staleControllerTunnels = @(Get-CimInstance Win32_Process -Filter "Name='cloudflared.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -match '--url\s+http://127\.0\.0\.1:5080(\s|$)' })
foreach ($process in $staleControllerTunnels) {
    Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue
}
if ($staleControllerTunnels.Count) {
    Write-Host "Stopped $($staleControllerTunnels.Count) previous controller tunnel process(es)." -ForegroundColor Yellow
}

$stdout = Join-Path $env:TEMP ('remotelink-cloudflared-' + [guid]::NewGuid().ToString('N') + '.out.log')
$stderr = Join-Path $env:TEMP ('remotelink-cloudflared-' + [guid]::NewGuid().ToString('N') + '.err.log')
$tunnel = $null
$tray = $null
$environmentNames = @(
    'RemoteLink__Address',
    'RemoteLink__Port',
    'RemoteLink__CloudflareHost',
    'RemoteLink__TailscaleHost'
)
$previousEnvironment = @{}
foreach ($name in $environmentNames) {
    $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
try {
    $tunnel = Start-Process -FilePath $cloudflaredPath `
        -ArgumentList @('tunnel', '--no-autoupdate', '--url', 'http://127.0.0.1:5080') `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr

    $deadline = [DateTimeOffset]::UtcNow.AddSeconds(45)
    $publicHost = $null
    while ([DateTimeOffset]::UtcNow -lt $deadline) {
        if ($tunnel.HasExited) {
            $details = @($stdout, $stderr) | Where-Object { Test-Path -LiteralPath $_ } |
                ForEach-Object { Get-Content -LiteralPath $_ -Raw }
            throw "cloudflared exited before creating a tunnel. $($details -join [Environment]::NewLine)"
        }
        foreach ($log in @($stdout, $stderr)) {
            if (Test-Path -LiteralPath $log) {
                $contents = Get-Content -LiteralPath $log -Raw
                if ($contents -match 'https://([a-z0-9-]+\.trycloudflare\.com)') {
                    $publicHost = $Matches[1].ToLowerInvariant()
                    break
                }
            }
        }
        if ($publicHost) { break }
        Start-Sleep -Milliseconds 250
    }
    if (!$publicHost) { throw 'cloudflared did not report a Quick Tunnel address within 45 seconds. Check the internet connection and the cloudflared log.' }

    $env:RemoteLink__Address = '127.0.0.1'
    $env:RemoteLink__Port = '5080'
    $env:RemoteLink__CloudflareHost = $publicHost
    Remove-Item Env:\RemoteLink__TailscaleHost -ErrorAction SilentlyContinue
    $tray = Start-Process -FilePath $TrayExecutable -WindowStyle Hidden -PassThru

    $deadline = [DateTimeOffset]::UtcNow.AddSeconds(30)
    $ready = $false
    while ([DateTimeOffset]::UtcNow -lt $deadline -and !$tray.HasExited -and !$tunnel.HasExited) {
        try {
            $health = Invoke-RestMethod -Uri "https://$publicHost/health" -TimeoutSec 3
            if ($health.status -eq 'ready' -and $health.protocol -eq 1) { $ready = $true; break }
        } catch { }
        Start-Sleep -Milliseconds 500
    }
    if (!$ready) { throw 'The public controller did not become reachable. Open RemoteLink Connection Details to check whether its companion started.' }

    $profilePath = Join-Path $env:LOCALAPPDATA 'RemoteLink\active-quick-tunnel.json'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $profilePath)) | Out-Null
    $profileTemp = $profilePath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        @{
            ControllerHost = $publicHost
            ControllerPid = $tunnel.Id
            ControllerStarted = $tunnel.StartTime.ToUniversalTime().Ticks
            SignalingOrigin = if ($SignalingTunnel) { $env:REMOTELINK_PILOT_ORIGIN } else { $null }
            SignalingPid = if ($SignalingTunnel) { $SignalingTunnel.Id } else { $null }
            SignalingStarted = if ($SignalingTunnel) { $SignalingTunnel.StartTime.ToUniversalTime().Ticks } else { $null }
        } | ConvertTo-Json -Compress | Set-Content -LiteralPath $profileTemp -Encoding UTF8
        if (Test-Path -LiteralPath $profilePath) {
            [IO.File]::Replace($profileTemp, $profilePath, [NullString]::Value)
        } else {
            [IO.File]::Move($profileTemp, $profilePath)
        }
    }
    finally {
        Remove-Item -LiteralPath $profileTemp -Force -ErrorAction SilentlyContinue
    }

    Write-Host ''
    Write-Host 'RemoteLink temporary cross-network pilot is running.' -ForegroundColor Green
    Write-Host "Public controller: https://$publicHost/"
    Write-Host 'In the RemoteLink tray, choose Pair Device and scan the fresh QR on your Android phone.'
    Write-Host 'The pairing is still approved on Windows; keep this PowerShell window and the PC online.'
    Write-Host 'This temporary address changes when the tunnel restarts. Stop with Ctrl+C, then exit RemoteLink from its tray menu.'
    Write-Host 'No router port was opened. The Windows companion listens only on 127.0.0.1.'
    Write-Host ''
    $failedHealthChecks = 0
    while (!$tunnel.HasExited) {
        Start-Sleep -Seconds 10
        if ($tunnel.HasExited) { break }

        $recentErrors = @(Get-Content -LiteralPath $stderr -Tail 80 -ErrorAction SilentlyContinue)
        if ($recentErrors -match 'Unauthorized: Tunnel not found') {
            throw 'Cloudflare retired this temporary tunnel. Restart RemoteLink setup, then scan the new Pair Device QR; the old address cannot resolve anymore.'
        }

        try {
            $health = Invoke-RestMethod -Uri "https://$publicHost/health" -TimeoutSec 4
            if ($health.status -eq 'ready' -and $health.protocol -eq 1) {
                $failedHealthChecks = 0
                continue
            }
        } catch { }

        $failedHealthChecks++
        if ($failedHealthChecks -ge 3) {
            throw 'The temporary Cloudflare address stopped reaching RemoteLink. Restart setup to create a fresh address, then scan the new Pair Device QR. Your approved phone identity is stored on this PC.'
        }
    }
    if ($tunnel.HasExited) {
        throw 'Cloudflare Tunnel exited. Restart RemoteLink setup; it will create a fresh address and pairing QR.'
    }
}
finally {
    if ($tunnel -and !$tunnel.HasExited) {
        Stop-Process -Id $tunnel.Id -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue
    foreach ($name in $previousEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name], 'Process')
    }
}
