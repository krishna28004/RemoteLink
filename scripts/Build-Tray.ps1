param(
    [string]$Dotnet = "$env:USERPROFILE\Documents\Codex\2026-11-15\wan\work\remotelink-sdk\dotnet.exe",
    [string]$Output
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
if (!$Output) { $Output = Join-Path $repository 'artifacts\tray' }
$Output = [System.IO.Path]::GetFullPath($Output)
$companion = Join-Path $output 'companion'
if (!(Test-Path -LiteralPath $Dotnet)) { throw "No .NET SDK at $Dotnet" }
New-Item -ItemType Directory -Path $companion -Force | Out-Null
& $Dotnet publish (Join-Path $repository 'windows-companion\RemoteLink.Companion.csproj') -c Release -p:UseAppHost=false -o $companion
if ($LASTEXITCODE -ne 0) { throw 'Companion publish failed.' }
& $Dotnet publish (Join-Path $repository 'windows-tray\RemoteLink.Tray.csproj') -c Release -o $output
if ($LASTEXITCODE -ne 0) { throw 'Tray publish failed.' }

# Use the Windows GUI executable. The development SDK supplies its runtime
# and starts the LAN companion without a console.
# The release installer will replace this with a runtime prerequisite and app shortcut.
$target = Join-Path $output 'RemoteLink.Tray.exe'
$runtime = Split-Path -Parent $Dotnet
$launcher = Join-Path $output 'Open RemoteLink.vbs'
$vbs = @"
Set shell = CreateObject("WScript.Shell")
Set processEnv = shell.Environment("Process")
processEnv("DOTNET_ROOT") = "$runtime"
processEnv("REMOTELINK_DOTNET") = "$Dotnet"
shell.Run """$target""", 1, False
"@
[System.IO.File]::WriteAllText($launcher, $vbs, [System.Text.Encoding]::ASCII)
Write-Host "Ready: $launcher"
