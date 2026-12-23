param(
    [string]$Device = "venu441mm",
    [switch]$RunSimulator
)

$ErrorActionPreference = "Stop"

# Ensure Java from Eclipse Temurin is on PATH in fresh shells
$jdkBin = Get-ChildItem "C:\Program Files\Eclipse Adoptium\jdk-*\bin" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
if ($jdkBin -and ($env:Path -notlike "*$jdkBin*")) {
    $env:Path = "$jdkBin;$env:Path"
}

$sdkCfg = "$env:APPDATA\Garmin\ConnectIQ\current-sdk.cfg"
if (-not (Test-Path $sdkCfg)) {
    throw "Connect IQ SDK not configured ($sdkCfg missing). Run Connect IQ SDK Manager first."
}
$sdkDir = (Get-Content $sdkCfg -Raw).Trim()
$monkeyc = Join-Path $sdkDir "bin\monkeyc.bat"
$keyFile = "$env:APPDATA\Garmin\ConnectIQ\developer_key.der"
$deviceDir = "$env:APPDATA\Garmin\ConnectIQ\Devices\$Device"

if (-not (Test-Path $deviceDir)) {
    Write-Host ""
    Write-Host "Device profile '$Device' is not downloaded yet." -ForegroundColor Yellow
    Write-Host "Please open C:\Users\Enter\ConnectIQ-SDK-Manager\sdkmanager.exe, sign in with your Garmin account," -ForegroundColor Yellow
    Write-Host "go to the 'Devices' tab, check 'Venu 4, 41mm' ($Device), click Download, then re-run .\build.ps1." -ForegroundColor Yellow
    exit 2
}

$outDir = Join-Path $PSScriptRoot "bin"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$prgOut = Join-Path $outDir "GeminiNoir-$Device.prg"

Write-Host "Compiling Gemini Noir Watch Face for $Device ..." -ForegroundColor Cyan
& $monkeyc -d $Device -f (Join-Path $PSScriptRoot "monkey.jungle") -o $prgOut -y $keyFile -w -l 2
if ($LASTEXITCODE -ne 0) {
    throw "monkeyc compilation failed with exit code $LASTEXITCODE"
}

Write-Host "Build succeeded: $prgOut" -ForegroundColor Green
Write-Host "USB sideload: connect Venu 4 via USB and copy $prgOut to \GARMIN\APPS\" -ForegroundColor Cyan

if ($RunSimulator) {
    $sim = Join-Path $sdkDir "bin\simulator.exe"
    $monkeydo = Join-Path $sdkDir "bin\monkeydo.bat"
    Start-Process $sim
    Start-Sleep -Seconds 3
    & $monkeydo $prgOut $Device
}
