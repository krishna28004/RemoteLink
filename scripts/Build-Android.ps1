param(
    [string]$FlutterPath = 'flutter.bat',
    [string]$AndroidSdk = $env:ANDROID_HOME
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$app = Join-Path $repository 'android-app'
$setup = Join-Path $repository 'setup'
$registrant = Join-Path $app 'android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java'

if (!$AndroidSdk) { throw 'Set ANDROID_HOME to the Android SDK path.' }
$analyzer = Join-Path $AndroidSdk 'cmdline-tools\latest\bin\apkanalyzer.bat'
if (!(Test-Path -LiteralPath $analyzer)) { throw "Android SDK apkanalyzer is missing: $analyzer" }

Push-Location $app
try {
    & $FlutterPath pub get
    if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency setup failed.' }
    if (!(Test-Path -LiteralPath $registrant) -or
        !(Select-String -LiteralPath $registrant -Pattern 'FlutterSecureStoragePlugin' -Quiet)) {
        throw 'Secure-storage plugin registration was not generated.'
    }

    & $FlutterPath build apk --release --split-per-abi --target-platform android-arm64 --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Android build failed.' }

    $apk = Join-Path $app 'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk'
    if (!(Test-Path -LiteralPath $apk)) { throw 'ARM64 APK is missing.' }
    $registrationCode = & $analyzer dex code --class io.flutter.plugins.GeneratedPluginRegistrant $apk
    if ($LASTEXITCODE -ne 0 -or
        !($registrationCode | Select-String 'Error registering plugin flutter_secure_storage' -Quiet)) {
        throw 'APK does not contain the secure-storage plugin registration.'
    }

    New-Item -ItemType Directory -Path $setup -Force | Out-Null
    Copy-Item -LiteralPath $apk -Destination (Join-Path $setup 'RemoteLink Android.apk') -Force
    Write-Host 'Verified Android APK is ready in the setup folder.' -ForegroundColor Green
}
finally { Pop-Location }
