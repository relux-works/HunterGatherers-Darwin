# Packaged Android gameplay test

Use an accelerated Android emulator or a dedicated lab device with an up-to-date System WebView. From `Portable/android/`, build the test-only application and its instrumentation:

```sh
./gradlew :app:assembleSmoke :app:assembleSmokeAndroidTest
adb devices
python3 ../scripts/android-smoke.py --serial emulator-5554
```

Replace the example serial with the intended device. For a dedicated physical lab device add `--lab-device`. Set `ANDROID_HOME` to an SDK with Platform Tools and Build Tools 36.0.0. A private adb server can be selected with `--adb-port`. The runner also accepts explicit `--adb`, `--aapt`, `--apk` and `--test-apk` paths.

The runner verifies both package identities and their offline manifests before installation. It only targets `org.tundraclans.game.smoke` and its instrumentation package. The smoke application has its own sandbox and no Internet permission. The device's connectivity and WebView configuration stay under operator control.

The first instrumentation process cold-opens the bundled HTTPS origin, creates a local match through visible game controls, selects a legal location, places the tile and passes on placing a figure. It verifies both persisted move records, checks the next player's placement screen and restores the exact record after Activity recreation. The host then force-stops only the smoke application. A second instrumentation process proves that its process ID changed and resumes the same persisted turn. The test drives DOM controls in a real device WebView. Touch gesture ergonomics and sustained timing on physical hardware require separate QA.

The accelerated-device run is separate from the build job. CI verifies that both instrumentation APKs compile. The runner reports success only after AndroidJUnitRunner reports one passing test in each process.
