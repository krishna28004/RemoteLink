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

$createCertificate = !(Test-Path -LiteralPath $certificateDirectory)
if (!$createCertificate -and (!(Test-Path -LiteralPath $certificate -PathType Leaf) -or
    !(Test-Path -LiteralPath $publicCa -PathType Leaf))) {
    throw "Certificate files are missing. Move or rename $certificateDirectory before retrying."
}

$prompt = if ($createCertificate) { 'Create a certificate password (at least 12 characters)' } else { 'Enter your certificate password' }
$secret = Read-Host $prompt -AsSecureString
$password = [pscredential]::new('RemoteLink', $secret).GetNetworkCredential().Password
if ($createCertificate -and $password.Length -lt 12) { throw 'Use at least 12 characters for the certificate password.' }

if ($createCertificate) {
    $OutputEncoding = [Text.UTF8Encoding]::new($false)
    $password | & $dotnet run --project (Join-Path $repository 'tools/LanCertificate') -- $Address $certificateDirectory
    if ($LASTEXITCODE -ne 0) { throw 'Could not generate the temporary LAN certificate.' }
}

$settings = @{
    RemoteLink__Address = $Address
    RemoteLink__Hostname = $Address
    RemoteLink__Certificate = $certificate
    RemoteLink__CertificatePassword = $password
}
$previous = @{}
try {
    foreach ($name in $settings.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $settings[$name])
    }
    Write-Host "Install this public CA certificate on Android: $publicCa"
    Write-Host 'Keep the PFX on this PC. If Windows Firewall prompts, allow Private networks only.'
    Write-Host "After installing the certificate, open https://${Address}:5078/health on Android."
    Write-Host 'Type pair in this window to generate the pairing link. Press Ctrl+C when finished.'
    & $dotnet run --project (Join-Path $repository 'windows-companion')
    if ($LASTEXITCODE -ne 0) { throw "RemoteLink exited with code $LASTEXITCODE." }
}
finally {
    foreach ($name in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previous[$name])
    }
}
