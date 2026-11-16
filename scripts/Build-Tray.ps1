param(
    [string]$Dotnet = "$env:USERPROFILE\Documents\Codex\2026-11-15\wan\work\remotelink-sdk\dotnet.exe"
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$output = Join-Path $repository 'artifacts\tray'
$companion = Join-Path $output 'companion'
if (!(Test-Path -LiteralPath $Dotnet)) { throw "No .NET SDK at $Dotnet" }
New-Item -ItemType Directory -Path $companion -Force | Out-Null
& $Dotnet publish (Join-Path $repository 'windows-companion\RemoteLink.Companion.csproj') -c Release -p:UseAppHost=false -o $companion
if ($LASTEXITCODE -ne 0) { throw 'Companion publish failed.' }
& $Dotnet publish (Join-Path $repository 'windows-tray\RemoteLink.Tray.csproj') -c Release -p:UseAppHost=false -o $output
if ($LASTEXITCODE -ne 0) { throw 'Tray publish failed.' }

# A double-click launcher keeps the development SDK and console out of sight.
# The release installer will replace this with a runtime prerequisite and app shortcut.
$target = Join-Path $output 'RemoteLink.Tray.dll'
$launcher = Join-Path $output 'Open RemoteLink.vbs'
$vbs = @"
Set shell = CreateObject("WScript.Shell")
shell.Run """$Dotnet"" ""$target""", 0, False
"@
[System.IO.File]::WriteAllText($launcher, $vbs, [System.Text.Encoding]::ASCII)
Write-Host "Ready: $launcher"
