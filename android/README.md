# Android — AREF AI HUB (Flutter)

```bash
flutter pub get
flutter run -d <device>
flutter build apk --release          # APK
flutter build appbundle --release    # AAB for Play Store
```

- Real provider website is shown in `WebView` (`lib/screens/workspace_screen.dart`).
- If a provider blocks embedding, the app falls back to the system browser.
- Sessions are kept in `flutter_secure_storage` (OS keystore), never in plain text.
- **Not tested in this environment:** Flutter is not installed here, so no APK
  was built locally. See `TEST_REPORT.md` and `.github/workflows/android.yml`.
