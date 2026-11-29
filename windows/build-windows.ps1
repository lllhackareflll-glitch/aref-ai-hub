# Build the Windows release + installer (run on a Windows machine, from the repo root).
$ErrorActionPreference = "Stop"
flutter config --enable-windows-desktop
Set-Location android
if (-not (Test-Path "windows")) { flutter create --platforms=windows . }
flutter pub get
flutter analyze --no-fatal-infos
flutter build windows --release
# The release folder must contain the app exe, the Flutter engine DLL
# and the asset bundle — otherwise the installer ships a black screen.
$release = "build\windows\x64\runner\Release"
foreach ($f in @("aref_ai_hub.exe", "flutter_windows.dll")) {
    if (-not (Test-Path (Join-Path $release $f))) { throw "Missing required file: $f" }
}
if (-not (Test-Path (Join-Path $release "data\flutter_assets"))) { throw "Missing data\flutter_assets" }
Set-Location ..
# The installer bundles the WebView2 Evergreen bootstrapper (see
# windows/installer.iss). Download Microsoft's official bootstrapper
# if it is not already there.
$wv = "windows\MicrosoftEdgeWebView2RuntimeInstallerX64.exe"
if (-not (Test-Path $wv)) {
    Invoke-WebRequest -Uri "https://go.microsoft.com/fwlink/p/?LinkId=2124703" -OutFile $wv
}
if (Test-Path "C:\Program Files (x86)\Inno Setup 6\ISCC.exe") {
    & "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" windows\installer.iss
} else {
    Write-Host "Inno Setup not found — release build is in android\build\windows\x64\runner\Release"
}
