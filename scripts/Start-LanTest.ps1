param(
    [string]$Address = '192.168.1.3'
)

$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'Start-LanTest-Simple.ps1') -Address $Address
