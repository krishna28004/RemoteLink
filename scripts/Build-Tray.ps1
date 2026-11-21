param(
    [string]$Dotnet,
    [string]$Output,
    [switch]$Standalone
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
if (!$Output) { $Output = Join-Path $repository 'artifacts\tray' }
$Output = [System.IO.Path]::GetFullPath($Output)

if (!$Dotnet) {
    $dotnetCommand = Get-Command dotnet.exe -ErrorAction SilentlyContinue
    if (!$dotnetCommand) { $dotnetCommand = Get-Command dotnet -ErrorAction SilentlyContinue }
    if (!$dotnetCommand) {
        throw 'The .NET 10 SDK is required to build this development package. Install it from https://dotnet.microsoft.com/download/dotnet/10.0, reopen this window, and try again.'
    }
    $Dotnet = $dotnetCommand.Source
} elseif (!(Test-Path -LiteralPath $Dotnet -PathType Leaf)) {
    $dotnetCommand = Get-Command $Dotnet -ErrorAction SilentlyContinue
    if (!$dotnetCommand) { throw "Could not find the .NET CLI: $Dotnet" }
    $Dotnet = $dotnetCommand.Source
}

$sdkVersions = & $Dotnet --list-sdks
if ($LASTEXITCODE -ne 0 -or !($sdkVersions | Where-Object { $_ -match '^10\.' })) {
    throw 'RemoteLink requires the .NET 10 SDK to build. Install it from https://dotnet.microsoft.com/download/dotnet/10.0.'
}

$companion = Join-Path $output 'companion'
New-Item -ItemType Directory -Path $companion -Force | Out-Null
& $Dotnet publish (Join-Path $repository 'windows-companion\RemoteLink.Companion.csproj') -c Release "-p:UseAppHost=$($Standalone.IsPresent.ToString().ToLowerInvariant())" -p:NuGetAudit=false --ignore-failed-sources -o $companion
if ($LASTEXITCODE -ne 0) { throw 'Companion publish failed.' }
& $Dotnet publish (Join-Path $repository 'windows-tray\RemoteLink.Tray.csproj') -c Release -p:NuGetAudit=false --ignore-failed-sources -o $output
if ($LASTEXITCODE -ne 0) { throw 'Tray publish failed.' }

# Use the Windows GUI executable. The development SDK supplies its runtime
# and starts the LAN companion without a console.
# The release installer will replace this with a runtime prerequisite and app shortcut.
$target = Join-Path $output 'RemoteLink.Tray.exe'
if ($Standalone) { Write-Host "Ready: $target"; return }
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
