# Android verification

Run Gradle from `Portable/android`. Build output and screenshot paths below are relative to that directory. Use a disposable emulator for the instrumentation suites. The fixtures have separate application IDs so they can coexist with the installed game.

## Host tests

```sh
./gradlew :app:testDebugUnitTest
```

The suite runs the actual QuickJS JVM binary on the shared rules, exercises classic/variant and catalog replay with invalid placement controls, and connects two Kotlin room clients to the real Node service for turn authorization, chat, reactions, tile pins and durable seat restoration. Native graphics tests use Robolectric/Skia to render the Compose application at phone and tablet sizes. They check that the board has loaded its artwork and that tablet controls sit beside the board. Images are written to `app/build/reports/native-screens/`.

## Offline native match on an emulator or device

```sh
./gradlew :app:assembleSmoke :app:assembleSmokeAndroidTest
adb -s SERIAL install -r app/build/outputs/apk/smoke/app-smoke.apk
adb -s SERIAL install -r app/build/outputs/apk/androidTest/smoke/app-smoke-androidTest.apk
adb -s SERIAL shell am instrument -w -e class 'org.tundraclans.game.NativeTableTest#offlineTurnAndColdRestore' -e phase turn org.tundraclans.game.smoke.test/androidx.test.runner.AndroidJUnitRunner
adb -s SERIAL shell am force-stop org.tundraclans.game.smoke
adb -s SERIAL shell am instrument -w -e class 'org.tundraclans.game.NativeTableTest#offlineTurnAndColdRestore' -e phase restore org.tundraclans.game.smoke.test/androidx.test.runner.AndroidJUnitRunner
```

The `.smoke` manifest omits Internet permission. Phase one verifies that the view hierarchy contains no WebView, checks that placement is disabled without a selected legal cell, then plays a native turn. Phase two requires a different process and restores the exact record. With a normal display, screenshots can be retrieved with `adb -s SERIAL exec-out run-as org.tundraclans.game.smoke cat files/native-table.png > native-table.png`. Some automated test device images capture solid black surfaces; a black image does not verify how the game looks.

## Online Android to browser

```sh
./gradlew -PtundraTestBuildType=onlineSmoke :app:assembleOnlineSmoke :app:assembleOnlineSmokeAndroidTest
adb -s SERIAL install -r app/build/outputs/apk/onlineSmoke/app-onlineSmoke.apk
adb -s SERIAL install -r app/build/outputs/apk/androidTest/onlineSmoke/app-onlineSmoke-androidTest.apk
adb -s SERIAL reverse tcp:8080 tcp:8080
adb -s SERIAL shell am instrument -w -e class 'org.tundraclans.game.NativeOnlineTest#joinBrowserTable' -e endpoint http://127.0.0.1:8080/ -e code CODE org.tundraclans.game.onlineqa.test/androidx.test.runner.AndroidJUnitRunner
```

Start the normal development server and host a room in a browser before the final command. Use the actual six-character code. The native player joins as Android Birch and sends **Greetings from Android**. Reply with **Greetings from browser**, start the match and complete the host's first turn. The runner plays the next seat and waits for confirmation. Use `adb -s SERIAL reverse --remove tcp:8080` afterwards. This variant's temporary HTTP exception is scoped to literal loopback. The release manifest retains its cleartext restriction.

## Archive regression

The existing `PackagedGameTest` runs in the real private archive process on API 26+ using Android's `android:targetProcesses` support. Build its optional runner with `./gradlew -PtundraArchiveInstrumentation=true :app:assembleSmoke :app:assembleSmokeAndroidTest`, then use `python3 ../scripts/android-smoke.py --archive --serial SERIAL`. These Gradle configurations use the same test APK output filename; keep the two test APKs under distinct filenames when distributing both. The normal build and default helper still target the native game process. The archive test requires a functioning system WebView. A broken provider does not count as a successful archived turn. On API 24–25 the normal archive and native app run with the same isolation, but Android cannot target a secondary process for this in-process WebView instrumentation.

The archive runner itself can be verified without loading WebView:

```sh
adb -s SERIAL shell am instrument -w -e class 'org.tundraclans.game.PackagedGameTest#archiveRunnerHasRealProcessAndSandbox' org.tundraclans.game.smoke.test/org.tundraclans.game.ArchiveTestRunner
```

Separately, `NativeArchiveFaultTest#archiveProcessLossReturnsToNativeSave` runs with the regular AndroidJUnitRunner on the disposable smoke package. It stops only that package's private archive process during an actual visit and verifies that the native game PID and exact local record survive. No renderer or provider failure triggers an automatic archive retry.

The host test fixture `app/src/test/resources/archive-0.1.0.json` was produced by `engine/index.js` from the 0.1.0 web distribution, using Ancient Trails, seed `archive-v1-proof`, players Birch and Cedar, the first legal placement, and pass. The import test checks confirmation, successful replay and a rejected occupied-cell mutation that must leave the existing native save intact.

For media fault containment, run `NativeVoiceFaultTest#failedMediaProcessLeavesGameAlive` with the dedicated `.onlineqa` instrumentation runner on a disposable device. It terminates only the separate same-UID `:voice` process of that test APK and verifies Binder failure, cleared audio state and continued accessibility of the native game. This tests the process boundary independently of whether a particular WebRTC transport happens to fail. A reachable SFU and independent media peer are needed to verify real audio transport.

The room tests hold an earlier full chat response until a POST succeeds, then interrupt the connection before the next response. The accepted event must remain in durable history. Additional controls cover a receipt ahead of a gap, an authoritative epoch rollback, a broken optional replay mirror, and preserving the seat credential during repair. `LiveKitPermissionWireTest` verifies the pinned SDK's identity-only publisher scope and its nullable-SID regression separately from the live media test.

## Optional duplex microphone lab

Only the separate `.onlineqa` instrumentation build includes `NativeVoiceLiveTest`. It skips ordinary invocations. It requires an explicitly selected emulator (API 28+), the literal loopback game endpoint, a room code and `allowSyntheticMic=yes` before granting the disposable package its microphone permission. Use a private synthetic input device, not a physical microphone. Keep a second real browser seat publishing synthetic audio. Forward the game/signalling ports as needed and configure a genuinely reachable ICE/TURN media route; a successful WebSocket alone is insufficient.

```sh
adb -s SERIAL shell am instrument -w \
  -e class 'org.tundraclans.game.NativeVoiceLiveTest#publishToBrowser' \
  -e endpoint http://127.0.0.1:8080/ -e code CODE \
  -e allowSyntheticMic yes -e awaitBrowser yes \
  org.tundraclans.game.onlineqa.test/androidx.test.runner.AndroidJUnitRunner
```

The test uses the real UI, verifies fresh subscribed audio, and explicitly enables the microphone. After Android announces **Android microphone published**, the independent browser should send **Browser received Android audio** only after observing more than 15 actual Android RTP packets and positive audio energy. The native test checks the new reply from a different seat and holds publication for at least 22 seconds with a 120-second limit. Without `awaitBrowser=yes` the test checks local publication only and cannot qualify remote sound. It always disconnects on exit.
