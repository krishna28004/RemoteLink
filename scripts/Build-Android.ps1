param(
    [string]$FlutterPath = 'flutter.bat',
    [string]$AndroidSdk = $env:ANDROID_HOME,
    [switch]$Bundle,
    [switch]$ForceTurn
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$app = Join-Path $repository 'android-app'
$setup = Join-Path $repository 'setup'
$registrant = Join-Path $app 'android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java'
$keystore = Join-Path $app 'android\key.properties'
$dartDefines = if ($ForceTurn) { @('--dart-define=REMOTELINK_FORCE_TURN=true') } else { @() }

if (!$AndroidSdk) { throw 'Set ANDROID_HOME to the Android SDK path.' }
$analyzer = Join-Path $AndroidSdk 'cmdline-tools\latest\bin\apkanalyzer.bat'
if (!(Test-Path -LiteralPath $analyzer)) { throw "Android SDK apkanalyzer is missing: $analyzer" }
if (!(Test-Path -LiteralPath $keystore)) {
    Write-Warning 'android/key.properties is missing; release output is DEBUG-SIGNED and must not be distributed.'
}

Push-Location $app
try {
    & $FlutterPath pub get
    if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency setup failed.' }
    if (!(Test-Path -LiteralPath $registrant) -or
        !(Select-String -LiteralPath $registrant -Pattern 'FlutterSecureStoragePlugin' -Quiet)) {
        throw 'Secure-storage plugin registration was not generated.'
    }

    if ($Bundle) {
        & $FlutterPath build appbundle --release --no-pub @dartDefines
        if ($LASTEXITCODE -ne 0) { throw 'Android App Bundle build failed.' }
        $aab = Join-Path $app 'build\app\outputs\bundle\release\app-release.aab'
        if (!(Test-Path -LiteralPath $aab)) { throw 'Android App Bundle is missing.' }
        New-Item -ItemType Directory -Path $setup -Force | Out-Null
        Copy-Item -LiteralPath $aab -Destination (Join-Path $setup 'RemoteLink Android.aab') -Force
        Write-Host 'Android App Bundle is ready in the setup folder.' -ForegroundColor Green
        return
    }

    & $FlutterPath build apk --release --split-per-abi --target-platform android-arm64 --no-pub @dartDefines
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
