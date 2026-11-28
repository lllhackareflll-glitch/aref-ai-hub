# Build the Windows release + installer (run on a Windows machine, from the repo root).
$ErrorActionPreference = "Stop"
flutter config --enable-windows-desktop
Set-Location android
if (-not (Test-Path "windows")) { flutter create --platforms=windows . }
flutter pub get
flutter build windows --release
Set-Location ..
if (Test-Path "C:\Program Files (x86)\Inno Setup 6\ISCC.exe") {
    & "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" windows\installer.iss
} else {
    Write-Host "Inno Setup not found — release build is in android\build\windows\x64\runner\Release"
}
