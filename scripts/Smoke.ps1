param(
    [string]$Dotnet = 'dotnet',
    [int]$Port = 5087
)

$ErrorActionPreference = 'Stop'
$project = (Resolve-Path (Join-Path $PSScriptRoot '../windows-companion/RemoteLink.Companion.csproj')).Path
& $Dotnet build $project --nologo
if ($LASTEXITCODE -ne 0) { throw 'Companion build failed.' }

$assembly = Join-Path (Split-Path -Parent $project) 'bin/Debug/net10.0/RemoteLink.Companion.dll'
$process = Start-Process -FilePath $Dotnet -ArgumentList @(('"' + $assembly + '"'), "--RemoteLink:Port=$Port") -WindowStyle Hidden -PassThru
try {
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        if ($process.HasExited) { throw 'The companion exited during startup.' }
        try { $result = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 2 }
        catch {
            Start-Sleep -Milliseconds 200
            continue
        }
        if ($result.status -ne 'ready' -or $result.protocol -ne 1) {
            throw 'Unexpected health response.'
        }
        Write-Output "PASS: Companion health check at 127.0.0.1:$Port."
        return
    }
    throw 'The health endpoint never became reachable.'
}
finally {
    if (!$process.HasExited) { Stop-Process -Id $process.Id }
}
