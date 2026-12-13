# Android notification shade/sound — real proof route

Status: UNPROVEN until this runs green. The PAT used for pushes
has no `workflow` scope, so this job must be added to
`.github/workflows/android.yml` through the GitHub web UI
(browser edit), or by a token with workflow scope.

Add a second job to android.yml:

```yaml
  notif-evidence:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: "17"
      - uses: subosito/flutter-action@v2
        with:
          flutter-version: "3.35.1"
      - name: Scaffold Android runner if missing
        working-directory: android
        run: |
          if [ ! -d android ]; then flutter create --platforms=android .; fi
          rm -f test/widget_test.dart
      # NOTE: apply the same manifest/label/FragmentActivity/
      # permissions steps as the apk job before building, or
      # extract them into a composite action used by both jobs.
      - name: Emulator notification evidence
        uses: reactivecircus/android-emulator-runner@v2
        with:
          api-level: 34
          arch: x86_64
          profile: pixel_6
          working-directory: android
          script: |
            flutter pub get
            flutter build apk --debug
            adb install -r build/app/outputs/flutter-apk/app-debug.apk
            adb shell pm grant com.example.aref_ai_hub android.permission.POST_NOTIFICATIONS
            flutter test integration_test/notification_evidence_test.dart -d emulator-5554
            adb shell dumpsys notification --noredact > /tmp/notif.txt
            grep -q "com.example.aref_ai_hub" /tmp/notif.txt
            grep -q "turkbot_events" /tmp/notif.txt
            grep -qi "sound" /tmp/notif.txt
            echo "ANDROID SHADE EVIDENCE OK"
            grep -i -A3 -B3 "turkbot" /tmp/notif.txt | head -60
```

Package name verified from the 1.1.56 APK manifest:
`com.example.aref_ai_hub`. Channel: `turkbot_events`
(Importance.high, playSound, vibration) in
`os_notification_service.dart`.
