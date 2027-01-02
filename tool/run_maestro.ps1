[CmdletBinding()]
param(
    [string]$Device,
    [string]$Avd,
    [string]$MaestroHome = 'D:\Code\Android\Maestro\maestro',
    [string]$AndroidHome = 'D:\Code\Android\Sdk',
    [string]$Flutter = 'D:\Promgram Files\Code\MobileDevelopment\flutter\flutter_windows_3.41.7-stable\bin\flutter.bat',
    [string]$JavaHome = 'D:\Promgram Files\Code\MobileDevelopment\Android_Studio\jbr',
    [switch]$UseMaestro
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$adb = Join-Path $AndroidHome 'platform-tools\adb.exe'
$maestro = Join-Path $MaestroHome 'bin\maestro.bat'
foreach ($file in @($adb, $Flutter, (Join-Path $JavaHome 'bin\java.exe'))) {
    if (-not (Test-Path -LiteralPath $file)) { throw "找不到依赖：$file" }
}
if ($UseMaestro -and -not (Test-Path -LiteralPath $maestro)) {
    throw "找不到 Maestro：$maestro"
}

$devices = @(& $adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '^([^\s]+)\s+device\s*$' } | ForEach-Object { ($_ -split '\s+')[0] })
if (-not $Device -and $devices.Count -eq 0 -and $Avd) {
    $emulator = Join-Path $AndroidHome 'emulator\emulator.exe'
    if (-not (Test-Path -LiteralPath $emulator)) { throw "找不到模拟器：$emulator" }
    Start-Process -FilePath $emulator -ArgumentList @('-avd', $Avd, '-no-window', '-no-audio') -WindowStyle Hidden | Out-Null
    & $adb wait-for-device
    if ($LASTEXITCODE -ne 0) { throw '等待模拟器失败' }
    $devices = @(& $adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '^([^\s]+)\s+device\s*$' } | ForEach-Object { ($_ -split '\s+')[0] })
}
if (-not $Device) {
    if ($devices.Count -ne 1) { throw '请用 -Device 指定一个已连接设备；没有运行设备时可用 -Avd 指定已有模拟器。' }
    $Device = $devices[0]
}
if ($Device -notin $devices) { throw "设备未连接或未授权：$Device" }
$deadline = (Get-Date).AddMinutes(2)
do {
    $booted = (& $adb -s $Device shell getprop sys.boot_completed).Trim()
    if ($booted -eq '1') { break }
    Start-Sleep -Seconds 2
} while ((Get-Date) -lt $deadline)
if ($booted -ne '1') { throw "设备在两分钟内未启动完成：$Device" }

$runId = Get-Date -Format 'yyyyMMddHHmmssfff'
$suffix = 'r' + $runId
$appId = "com.example.asmr_club_client.$suffix"
$testName = "E2E$runId"
$results = Join-Path $root "build\android-e2e-results\$runId"
$apk = Join-Path $root 'build\app\outputs\flutter-apk\app-debug.apk'
$aapt = Get-ChildItem (Join-Path $AndroidHome 'build-tools') -Filter aapt.exe -File -Recurse |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
if (-not $aapt) { throw '找不到 Android build-tools 中的 aapt.exe' }
if (@(& $adb -s $Device shell pm path $appId).Count -ne 0) { throw "隔离测试包已存在：$appId" }
New-Item -ItemType Directory -Path $results -Force | Out-Null

$environmentNames = @('JAVA_HOME', 'ANDROID_HOME', 'ANDROID_SDK_ROOT', 'GRADLE_USER_HOME', 'ASMR_E2E_SUFFIX', 'MAESTRO_CLI_NO_ANALYTICS', 'MAESTRO_CLI_ANALYSIS_NOTIFICATION_DISABLED', 'PATH')
$previousEnvironment = @{}
foreach ($name in $environmentNames) { $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
Push-Location $root
try {
    $env:JAVA_HOME = $JavaHome
    $env:ANDROID_HOME = $AndroidHome
    $env:ANDROID_SDK_ROOT = $AndroidHome
    $env:GRADLE_USER_HOME = 'D:\Code\Android\Gradle'
    $env:ASMR_E2E_SUFFIX = $suffix
    $env:MAESTRO_CLI_NO_ANALYTICS = '1'
    $env:MAESTRO_CLI_ANALYSIS_NOTIFICATION_DISABLED = 'true'
    $env:PATH = "$(Join-Path $JavaHome 'bin');$(Join-Path $AndroidHome 'platform-tools');$env:PATH"

    & $Flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'Flutter 依赖安装失败' }
    & $Flutter build apk --debug --no-pub
    if ($LASTEXITCODE -ne 0) { throw '隔离测试包构建失败' }
    $badging = (& $aapt dump badging $apk | Select-Object -First 1)
    if ($LASTEXITCODE -ne 0 -or $badging -notmatch "^package: name='$appId'") {
        throw "APK 不是预期的隔离测试包：$appId"
    }

    if ($UseMaestro) {
        & $adb -s $Device install $apk
        if ($LASTEXITCODE -ne 0) { throw '安装隔离测试包失败' }
        & $maestro --device $Device test --env "APP_ID=$appId" --env "TEST_PLAYLIST=$testName" --format junit --output (Join-Path $results 'maestro.xml') --test-output-dir (Join-Path $results 'maestro') (Join-Path $root 'test\maestro\playlist.yaml')
        if ($LASTEXITCODE -ne 0) { throw 'Maestro 歌单管理用例失败' }
    }

    & $Flutter test integration_test/playlist_flow_test.dart -d $Device --no-pub 2>&1 |
        Tee-Object -FilePath (Join-Path $results 'flutter-test.log')
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Android 集成测试失败' }
    Write-Host "测试通过。报告：$results"
} finally {
    if (@(& $adb -s $Device shell pm path $appId).Count -ne 0) {
        & $adb -s $Device uninstall $appId | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Warning "未能卸载隔离测试包：$appId" }
    }
    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name], 'Process')
    }
    Pop-Location
}
