# Android verification

Run Gradle from `Portable/android`. Build output and screenshot paths below are relative to that directory. Use a disposable emulator for the instrumentation suites. The fixtures have separate application IDs so they can coexist with the installed game.

## Host tests

```sh
./gradlew :app:testDebugUnitTest
```

Gradle resolves Robolectric 4.18.1’s Android 15 (API 35) framework from Maven Central before it starts a host test. To prefetch just that framework, run `./gradlew :app:prepareRobolectricSdks`. The test worker loads the file from `app/build/robolectric/sdks/` in Robolectric's offline mode. Keep the framework coordinate in `app/build.gradle` in sync when upgrading Robolectric or changing the tested API. Once all Gradle dependencies are cached, `./gradlew --offline :app:testDebugUnitTest` runs the host suite.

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

### On-device placement gestures

After the offline smoke has prepared a saved table in the private `.smoke` emulator package, the optional test below performs a real drag from the held tile, clockwise rotation, a second drag from the board preview, and counterclockwise rotation. It checks the resulting legal/illegal confirmation state and leaves the original move record intact. A fresh drawing of the staged tile is saved as `files/native-staged.png`. The test requires the explicit argument and rejects other package IDs and physical devices. Use the same emulator serial and offline APK/test APK as above.

```sh
adb -s SERIAL shell am instrument -w \
  -e class 'org.tundraclans.game.NativeTableTest#dragAndMoveDraftWithoutCommitting' \
  -e checkDraftGestures yes \
  org.tundraclans.game.smoke.test/androidx.test.runner.AndroidJUnitRunner
adb -s SERIAL exec-out run-as org.tundraclans.game.smoke cat files/native-staged.png > native-staged.png
```

The native device table runner uses the AndroidX v2 Compose rule and its standard test dispatcher. It keeps recomposition on the test UI scheduler when real sprite decoding resumes from a worker. For a strict runner result use `am instrument -w -r` and verify the actual JUnit result plus the before/after record; a test code alone does not establish a successful drag.

The three-arm lake+tiger host fixture `android-water-162` exercises all eight real map touch targets, automatic focus pinned to the preceding Place/Pass control, per-turn zoom restoration, manual reframing and the non-ambiguous Role chooser at small scales. The user's Enlarge crowded role choices setting and system motion choice are honored. The screenshots and actual projected hit regions are checked with native Compose controls; root-space and window-space coordinates are translated at the board itself.

For the actual crowded role fixture, use a **separate disposable emulator profile with no saved local game**. The optional test refuses to replace any other save, including the primary turn/restore smoke match. Its only repeatable record is its own named QA fixture. It imports the genuine seeded 97-tile record, confirms the three-arm river tile, taps all eight separate marked sites, checks the pinned Pass location and then confirms the action. It captures the actual focused map as `files/native-three-arm-roles.png`.

```sh
adb -s SERIAL shell am instrument -w -r \
  -e class 'org.tundraclans.game.NativeTableTest#threeArmLakeFocusOnFreshEmulator' \
  -e crowdedRoleFixture yes \
  org.tundraclans.game.smoke.test/androidx.test.runner.AndroidJUnitRunner
```

On a fresh, disposable offline `.smoke` emulator, run the three-arm fixture above, followed by this Woodcut check with the default artwork, flat camera and automatic role zoom. It turns the actual straight-river tile once, presses and confirms its fisher, checks that the original fish is visible in both phases, and writes `files/native-woodcut-choice.png` and `files/native-woodcut-occupied.png`.

```sh
adb -s SERIAL shell am instrument -w -r \
  -e class 'org.tundraclans.game.NativeTableTest#archivedWoodcutOnFreshEmulator' \
  -e archivedWoodcutFixture yes \
  org.tundraclans.game.smoke.test/androidx.test.runner.AndroidJUnitRunner
```

The Woodcut check accepts an empty save slot, its own exact synthetic opening, or the completed named three-arm fixture. It restores a preceding three-arm game through the importer and verifies its record. Starting from an empty slot leaves the repeatable synthetic Woodcut game. Other records are rejected before the test writes anything. To run all checks on one profile, use **three-arm → Woodcut → ordinary turn → separate cold restore → drag**. The last three commands use `phase turn`, `phase restore` and `checkDraftGestures yes` as shown above. The host pixel tests separately compare the actual fish and deer in the straight and curved Woodcut paintings with the overlays suppressed at the same camera position.

To check the four optional New Horizons illustrations on the same disposable emulator, run the following after the ordinary turn/restore/drag sequence. It opens the real gallery, chooses Polar Night for HG Classic, rotates the tile and confirms a fisher. Gallery, pressed choice and occupied-table screenshots are written under `files/native-atelier-*.png`. The first picture of the following playable hand (`native-atelier-next-hand-first.png`) must match the current tile’s diagram or illustration before the runner waits for its skin. The final occupied-table capture must contain the selected painting.

```sh
adb -s SERIAL shell am instrument -w -r \
  -e class 'org.tundraclans.game.NativeTableTest#atelierOnFreshEmulator' \
  -e atelierFixture yes \
  org.tundraclans.game.smoke.test/androidx.test.runner.AndroidJUnitRunner
```

The test accepts an empty slot, its own known synthetic opening or the exact saved record attested by this emulator package's prior ordinary smoke check. For that attested record it restores the original bytes and the affected artwork preference. Every import checks the live save and pending confirmation immediately before invoking the real confirmation button. The ordinary app, archive WebView and room credentials are outside the fixture.

The host suite additionally exercises camera pinch, canceled/outside/occupied drops, a square that cannot fit in any orientation, lost seat authority, and explicit Piece/Pass confirmation on both normal phone and tablet layouts. On the board, N selects an adjacent square, R turns the draft, and Shift reverses direction. Touch and keyboard staging preserve orientation and never send a move by themselves.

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
