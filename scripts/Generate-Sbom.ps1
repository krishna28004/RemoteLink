param(
    [string]$Output = (Join-Path (Split-Path -Parent $PSScriptRoot) 'artifacts\sbom\remotelink.cdx.json'),
    [string]$FlutterPath = 'flutter.bat'
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$components = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)

function Add-Component([string]$Type, [string]$Name, [string]$Version, [string]$Purl) {
    if ([string]::IsNullOrWhiteSpace($Name) -or [string]::IsNullOrWhiteSpace($Version)) { return }
    if (!$components.ContainsKey($Purl)) {
        $components[$Purl] = [ordered]@{
            type = $Type
            name = $Name
            version = $Version
            purl = $Purl
        }
    }
}

$projects = @(
    'windows-companion\RemoteLink.Companion.csproj',
    'windows-tray\RemoteLink.Tray.csproj',
    'remote-signaling\RemoteLink.Signaling.csproj'
)

foreach ($project in $projects) {
    $path = Join-Path $repository $project
    $json = (& dotnet list $path package --include-transitive --format json 2>$null | Out-String)
    if ($LASTEXITCODE -ne 0) { throw "dotnet list package failed for $project" }
    $data = $json | ConvertFrom-Json
    foreach ($framework in $data.projects.frameworks) {
        foreach ($package in @($framework.topLevelPackages) + @($framework.transitivePackages)) {
            if ($null -eq $package) { continue }
            $version = if ($package.resolvedVersion) { $package.resolvedVersion } else { $package.requestedVersion }
            Add-Component 'library' $package.id $version ("pkg:nuget/{0}@{1}" -f $package.id.ToLowerInvariant(), $version)
        }
    }
}

$flutter = Join-Path $repository 'android-app'
Push-Location $flutter
try {
    $pubJson = (& $FlutterPath pub deps --json 2>$null | Out-String)
    if ($LASTEXITCODE -ne 0) { throw 'flutter pub deps --json failed' }
    $pub = $pubJson | ConvertFrom-Json
    foreach ($package in $pub.packages) {
        if ($package.name -eq $pub.root) { continue }
        Add-Component 'library' $package.name $package.version ("pkg:pub/{0}@{1}" -f $package.name, $package.version)
    }
}
finally { Pop-Location }

$version = (Select-String -LiteralPath (Join-Path $repository 'android-app\pubspec.yaml') -Pattern '^version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()
$bom = [ordered]@{
    bomFormat = 'CycloneDX'
    specVersion = '1.5'
    version = 1
    metadata = [ordered]@{
        timestamp = [DateTimeOffset]::UtcNow.ToString('o')
        component = [ordered]@{
            type = 'application'
            name = 'RemoteLink'
            version = $version
        }
        tools = @([ordered]@{ vendor = 'RemoteLink'; name = 'Generate-Sbom.ps1'; version = '1' })
    }
    components = @($components.Values | Sort-Object { $_.purl })
}

$directory = Split-Path -Parent $Output
New-Item -ItemType Directory -Path $directory -Force | Out-Null
$bom | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $Output -Encoding UTF8
Write-Host ("SBOM written to {0} with {1} components." -f $Output, $components.Count) -ForegroundColor Green
