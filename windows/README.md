# Windows — AREF AI HUB

The Windows app shares the Flutter codebase in `android/lib/` (Flutter
supports Windows desktop from the same Dart code).

```powershell
flutter config --enable-windows-desktop
flutter pub get
flutter run -d windows
flutter build windows --release
```

Installer: see `windows/installer.iss` (Inno Setup). It bundles the release
build, creates a Start Menu entry, and never bundles secrets, sessions or
browser profiles.

The local worker (`workers/browser_runner.py`, Playwright) runs on Windows
and owns one isolated browser profile per account.

**Not tested in this environment:** no Windows machine or Flutter SDK is
available here, so no EXE was built locally. See `TEST_REPORT.md` and
`.github/workflows/windows.yml`.
