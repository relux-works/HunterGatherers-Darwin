# Tundra Clans for Android

The Android launcher opens a Kotlin/Jetpack Compose game. The camp, setup, turn controls, scores, field guide, settings, chat and voice channel are native screens. A hardware-accelerated Android Canvas draws the board, markers and tile art. Pinch or use the camera buttons to zoom. Players can also cycle through legal positions without touching precise map coordinates.

The board and controls stack on phones and sit side by side when enough width is available. Placing, passing and confirming remain accessible while the list of features scrolls. English and Russian are available from the system locale or from settings. Tilt, turn hints, haptics, and the optional original wooden tile sound can be changed independently. On Android 13+ the camp can show a single short AGSL light pass over the northern sky. It stops outside the foreground, honors system motion and power-saving settings, and can be disabled. Other devices show the complete still painting.

## Rules, artwork and old saves

`RulesRuntime.kt` runs the same packaged ES modules as the browser in QuickJS on a dedicated thread. The Android-only `assets/native/table.js` entry returns a typed projection of the current table and the canonical move record. Kotlin supplies player intents; the shared engine resolves legality, resources, scoring, menhir actions, extra turns and winners. Restoration replays accepted moves and verifies the catalog fingerprint.

Tundra Clans uses the current 97-tile deck. HG Classic supports New Horizons (97) and Ancient Trails (95). The build copies the 97 authored northern paintings from the existing `TILES_TUNDRA` asset catalog, checks the exact set of tile IDs, and makes them available to native bitmap decoding. The authoring source is `Portable/visuals/art.js`; `.scripts/apple/render-tundra-art.mjs` generates the shared paintings. Switching HG Classic artwork never changes the active deck. Earlier tiles retain their own Trail Map geometry. The original Woodcut, Living Ink and Scout Marks sets are available for the current classic deck.

Existing version 0.1 saves and room credentials remain in their original app sandbox. Choose **Web table & previous saved games** to continue a legacy room or saved game. For a local match, **Import local save** transfers a copy of the move history to native play. Replacing the current native local save requires confirmation and successful rule validation. The archive keeps the original. The archive is the only Activity that instantiates a WebView.

The compatibility Activity is private and runs in `:archive`, including on API 24 and 25. This is the app's only WebView process; it keeps the original default data directory and local HTTPS origin without a data-directory suffix. A fatal system provider failure cannot terminate the native board process. Ordinary Back is silent. If the archive terminates abnormally, the native game offers a manual retry and retains both sets of saves. Each explicit launch admits one archive process; a system attempt to recreate that visit in a replacement process does not reopen the provider.

## Network and media

Set the HTTPS base URL of the shared Tundra game service when hosting or joining. The explicit **Paste invitation** action accepts the browser's HTTPS link or `tundraclans://join?server=…&room=…`. A user-tapped custom link opens the review form with the server and code visible. Joining requires confirmation and leaves any existing seat intact. A local hotseat match works from a fresh install with all networking disabled. Online games use server-confirmed moves, a device-private seat credential and the latest persisted checkpoint. A disconnected device can inspect its board. Joining and hosting write an idempotent admission request before sending it.

Chat supports text, replies, reactions and map pins. Tapping a pin opens its location. Storage retains the bounded chat history and a single idempotent pending outgoing event. Filtering a participant affects this device. The native LiveKit SDK obtains a short-lived seat-bound grant from the server when a player explicitly joins the voice channel. It joins listen-only. Microphone publication requires a separate player action and Android's microphone permission. Push-to-talk handles the release even when initial publication is still underway. Leaving the table, losing the seat, or moving the app to the background releases audio. Camera capture and screen-sharing permissions are excluded.

The release transport only accepts HTTPS game services and secure WebSocket media URLs. The debug and isolated online QA variants additionally allow HTTP on the literal hosts `localhost` and `127.0.0.1` for adb-reverse integration. Credentials and media tokens must not be included in bug reports. The latter are kept in memory only.

The official media SDK runs in a private, nonexported bound Android service in the `:voice` process. The game process owns the seat and requests a fresh grant only after the player selects audio. A failed native media process clears the UI connection through Binder death without terminating the table. The service requires a confirmed selected ICE/DTLS transport before displaying listening status. Failed microphone publication returns to listening only after microphone absence or mute is confirmed.

Microphone capture uses LiveKit's standard Java audio device module, configured through its public SDK customizer for 48 kHz mono PCM16 input with VOICE_COMMUNICATION. Playback and system audio routing retain the SDK defaults. An input unable to open this format leaves listening available. The capture and output lifecycle stays owned by the SDK. Independent per-stream receive, RTCP and consent counters distinguish real media progress from historical packets; a finite grace period covers renegotiation and late statistics without treating unacknowledged sends as proof of delivery.

The pinned LiveKit Android 2.32.0 serializer writes both participant identity and SID to proto string setters. The app supplies each seat's actual participant identity and the protobuf default empty string for its unused SID. A JVM test invokes the SDK's real serializer and compares the output to the identity-only message. Publisher permissions are prepared before enabling a microphone and refreshed when the room roster changes. Signalling success alone does not establish a working audio path. Debug-only diagnostics report state categories and aggregate evidence, without addresses, room codes, tokens, track identifiers or SDP.

## Build and package

Use Node 22+, JDK 21, the committed Gradle wrapper, Android SDK Platform 37.1 and Build Tools 37.0.0. The package targets API 36 and installs on API 24+ for arm64-v8a, armeabi-v7a and x86_64. Each shipped ABI includes both the rules runtime and voice libraries.

```sh
cd Portable/android
./gradlew :app:assembleDebug :app:testDebugUnitTest
./gradlew :app:assembleQa :app:bundleRelease
./gradlew -PtundraAbi=arm64-v8a :app:assembleQa
```

Artifacts are produced in `app/build/outputs/apk/` and `app/build/outputs/bundle/release/`. Save the universal QA APK before requesting a single-ABI QA build; both use the same output filename. Debug and optimized QA APKs use a local development signing key. Production release signing belongs to the publisher. Use the Android App Bundle for per-device delivery.

An in-place sideload upgrade must preserve its signing certificate. To sign QA with the existing Android development store, pass `-PtundraQaKeyStore=/absolute/path/to/existing-debug.keystore`. This uses the store in place. Compare the public certificate SHA-256 from `apksigner verify --print-certs` on both APKs before upgrading. The release variant is left unsigned.

`tools/verify-package.py` checks packaged tile bytes, the exact supported ABIs, and the ELF segment/ZIP alignment of 64-bit native libraries. [Native tests and emulator commands](TESTING.md)
