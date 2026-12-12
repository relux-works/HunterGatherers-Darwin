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

The existing `PackagedGameTest` remains available for the explicitly selected previous-version Activity. Its JavaScript/WebView coverage applies to the archive. Use the native smoke suite above to qualify the current launcher. Store signing, target-hardware performance, microphone routing and a production media deployment have separate release checks.

The host test fixture `app/src/test/resources/archive-0.1.0.json` was produced by `engine/index.js` from the 0.1.0 web distribution, using Ancient Trails, seed `archive-v1-proof`, players Birch and Cedar, the first legal placement, and pass. The import test checks confirmation, successful replay and a rejected occupied-cell mutation that must leave the existing native save intact.

For media fault containment, run `NativeVoiceFaultTest#failedMediaProcessLeavesGameAlive` with the dedicated `.onlineqa` instrumentation runner on a disposable device. It terminates only the separate same-UID `:voice` process of that test APK and verifies Binder failure, cleared audio state and continued accessibility of the native game. This tests the process boundary independently of whether a particular WebRTC transport happens to fail. A reachable SFU and independent media peer are needed to verify real audio transport.

The room tests hold an earlier full chat response until a POST succeeds, then interrupt the connection before the next response. The accepted event must remain in durable history. Additional controls cover a receipt ahead of a gap, an authoritative epoch rollback, a broken optional replay mirror, and preserving the seat credential during repair. `LiveKitPermissionWireTest` verifies the pinned SDK's identity-only publisher scope and its nullable-SID regression separately from the live media test.
