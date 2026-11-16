param(
    [string]$Address = '192.168.1.3'
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$dotnet = Join-Path $env:USERPROFILE 'Documents\Codex\2026-11-15\wan\work\remotelink-sdk\dotnet.exe'
$certificateDirectory = Join-Path $env:USERPROFILE 'Documents\RemoteLink-LAN-Test'
$certificate = Join-Path $certificateDirectory 'remotelink-test-server.pfx'
$publicCa = Join-Path $certificateDirectory 'remotelink-test-ca.cer'

if (!(Test-Path -LiteralPath $dotnet)) { throw "The workspace .NET SDK was not found at $dotnet" }
if (!(Test-Path -LiteralPath $repository)) { throw "RemoteLink project folder was not found at $repository" }

if (!(Test-Path -LiteralPath $certificate)) {
    if (Test-Path -LiteralPath $certificateDirectory) {
        throw "Certificate folder already exists but the certificate is missing. Move or rename $certificateDirectory before retrying."
    }
    $characters = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%+='
    $bytes = [byte[]]::new(24)
    [Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
    $password = -join ($bytes | ForEach-Object { $characters[$_ % $characters.Length] })
    $password | & $dotnet run --project (Join-Path $repository 'tools/LanCertificate') -- $Address $certificateDirectory
    if ($LASTEXITCODE -ne 0) { throw 'Could not generate the temporary LAN certificate.' }
    Set-Clipboard $password
    Write-Output 'A strong PFX password was copied to your clipboard for the companion prompt.'
}

$env:RemoteLink__Address = $Address
$env:RemoteLink__Hostname = $Address
$env:RemoteLink__Certificate = $certificate
$env:RemoteLink__CertificatePassword = Get-Clipboard

Write-Output ''
Write-Output 'Install this public certificate on the Android phone:'
Write-Output $publicCa
Write-Output 'Keep the PFX on this PC. The PFX password is on your clipboard.'
Write-Output 'When Windows Firewall asks, allow RemoteLink on Private networks only.'
Write-Output 'Press Ctrl+C after the phone test to stop the companion.'
Write-Output ''
& $dotnet run --project (Join-Path $repository 'windows-companion')
