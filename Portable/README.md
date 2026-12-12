# Tundra Clans for web and Android

Tundra Clans is a tile-laying game for two to five people. Play around one screen or give each player their own seat in an online room. The portable client runs in the browser, as an installed PWA and inside the Android application. It shares rules, game records, artwork and controls across these three entry points.

## Play and host

From this directory, with Node.js 22 or later:

```sh
npm run build
npm start
```

Open `http://localhost:8080/`. The server binds to loopback by default. Building and serving use Node's standard library. The output is `../.temp/portable-dist/`. To choose another destination, run `node scripts/build.mjs /absolute/path/to/output`. The builder only replaces a directory it recognizes or an empty directory.

For a shared game, expose the room server behind an HTTPS reverse proxy. Route the web assets and `/api/v1/` to the same server at the domain root. Reverse proxies should allow GET requests to wait at least 30 seconds. The host chooses a mode, opens a room and shares its six-character code or invitation. Each other player joins from the same server. The host starts the game once two to five seats are occupied. On Android, enter the HTTPS address of the server in the online setup.

| Environment | Meaning |
| --- | --- |
| `HOST`, `PORT` | Listen address and port, default `127.0.0.1:8080`. Use `HOST=0.0.0.0` for direct LAN clients during development. |
| `DIST_DIR` | Absolute path to a built website. |
| `ROOM_DATA_DIR` | Private directory for room state. Default is `../.temp/portable-rooms/`. Put this directory on a persistent volume outside the public web root. |
| `ALLOWED_ORIGINS` | Comma-separated HTTPS origins that may use this server from separately hosted web clients. The server's own origin and the Android app asset origin work by default. |

Run one server process per room directory. It validates each move against the active player, current board and room revision. It acknowledges a move after replacing that room's saved record. If two commands use the same revision, at most one takes effect.

Before opening or joining a room, the client stores a random seat credential on the device. Retrying an interrupted request uses the same credential, including after reload. Different players may choose the same name. An online admission requires working local or tab-scoped storage. With only tab storage available, keep that tab open. When a later save fails, the interface distinguishes a memory-only seat from one with an earlier offline checkpoint.

Returning to camp keeps the online seat. An acknowledged lobby departure frees its seat and transfers host control to the next player. An interrupted departure can be retried. After play starts, a seat is reserved for its original device. The separate confirmed option to forget a room on this device discards that local credential and frees the device to join another room. It leaves the board and other seats in place. Local pass-and-play saves are independent.

During an outage, clients show the last confirmed board. Reconnection validates the server's current record. If an operator restored an earlier backup, the client displays that recovered board. A closed room or a permanently lost seat is distinguished from an interrupted connection.

The default limit is 512 rooms with up to five seats each. Room creation and join attempts share a 25-per-minute budget per connecting address. Behind a reverse proxy that budget applies to the proxy's address. Empty lobbies close when their final seat leaves. The server reclaims rooms after 30 days without a saved room change during startup or subsequent room creation. Restrict access to the persisted directory and its backups. The portable room protocol is independent of the native Swift relay protocol.

## Install and play offline

The static build may be served at a subpath, including on an HTTPS static host. Install the PWA through the browser's install action or Add to Home Screen. The first visit downloads a complete version with the engine, catalogs, fonts and tile artwork. Wait for the offline cache to finish before taking that device offline. The Android package includes the same assets on installation. Local games support offline play. Saved online rooms reopen with their last confirmed state and require a connection for moves. Browsers and operating systems control storage quotas and may clear site data.

The worker verifies each asset's build digest before activating an update. A previous client keeps using its installed version while that client is open. The next launch can adopt an already installed update. Local matches and rooms record their ruleset version.

## Android

Install JDK 17+ (the Linux build was verified with JDK 21), Node.js 22+, Android SDK Platform 36 and Build Tools 36.0.0. Set `ANDROID_HOME` to the SDK location. Gradle downloads the pinned distribution and dependencies on the first build. From this directory:

```sh
cd android
./gradlew :app:testDebugUnitTest :app:assembleDebug :app:assembleQa :app:assembleRelease :app:bundleRelease
```

On Windows use `gradlew.bat`. The Gradle task builds web assets before packaging. On Android 8 (API 26) and later the wrapper automatically reopens the table after a lost WebView renderer. Repeated failures show a native retry screen and preserve existing saves. The app ID is `org.tundraclans.game`, with minimum API 24 and target API 36. Use an up-to-date Android System WebView. The package requests Internet access for rooms. It stores saves in the app's sandbox, serves packaged content at a local HTTPS origin, blocks cleartext traffic and top-level navigation to external pages, and disables file and content-URI access.

API 24 is the Android package installation floor. The playable table also requires a WebView with ES modules, native modal dialogs, pointer events, ResizeObserver and Canvas 2D paths. The page checks these features before showing the game controls and gives update instructions in English or Russian when they are unavailable. Browser and WebView versions bundled by a device vendor vary. Chromium, Firefox and WebKit builds exercised in CI are covered by the browser tests. An exact older version requires testing on that runtime. [Native dialog support](https://developer.mozilla.org/en-US/docs/Web/API/HTMLDialogElement/showModal)

| Artifact | Path under `android/app/build/outputs/` | Use |
| --- | --- | --- |
| Development APK | `apk/debug/app-debug.apk` | Install with `adb install -r app-debug.apk`. Gradle signs it using the local development key. |
| Optimized QA APK | `apk/qa/app-qa.apk` | Installable release-mode build with debugging disabled, signed with the same local development key. |
| Release APK | `apk/release/app-release-unsigned.apk` | Sign with the owner's Android release key for direct distribution. |
| Release bundle | `bundle/release/app-release.aab` | Sign with the owner's upload key for Google Play. |

The Gradle wrapper is pinned to 9.5.0 with SHA-256 verification. The wrapper scripts and JAR are part of Gradle and carry the Apache License 2.0. Android Gradle Plugin 9.3.0 and AndroidX WebKit 1.14.0 are resolved from Google Maven.

## Verification

From this directory:

```sh
npm ci
npx playwright install chromium
npm run build
TUNDRA_TEST_DIST=../.temp/portable-dist node --test engine/tests/*.test.mjs scripts/rooms.test.mjs scripts/locale.test.mjs
npm run test:offline
```

Room tests use independent clients, an ephemeral local server and isolated temporary room data. They exercise lobby transfer, turn validation, duplicate requests, reconnect and server restart. The browser test installs the real service worker under a nested URL, attempts an update containing a mismatched catalog, then cold-opens an invitation while offline and checks the rules engine and icons. Linux browser tests require Playwright's documented host libraries.

## Materials

The portable renderer, interface and northern landscape are part of this project. The classic mode includes the project's original Scout Marks, Living Ink and Woodcut tile art. Font copyright notices and SIL Open Font License texts are included in `visuals/fonts/`. The repository's copyright notice applies to the project materials. The owner is selecting a public source license.

## Distribution archives

After building the website, `python3 scripts/package.py` creates `tundra-clans-web.zip`, `tundra-clans-server.zip` and their SHA-256 manifest in `../.temp/portable-artifacts/`. The web ZIP can be extracted onto an HTTPS static host. The server ZIP includes the prebuilt website, the authoritative engine and a Node entry point. Extract it and run `node start.mjs`, then open `http://localhost:8080/`. No npm installation is required for either distribution.

## Release ownership

The web and Node archives can be hosted on infrastructure of the operator's choice. A public project location, stable HTTPS service and store listing are separate publishing steps. The Android owner signs the release artifacts with the project's distribution or upload key. Native iOS packaging, Apple signing and on-device Apple QA require an Apple build environment. The portable browser surface can be tested independently on Safari, Chrome and Firefox. Set `TUNDRA_BROWSER=webkit` or `firefox` for the offline integration test after installing that Playwright browser.

The GitHub Actions workflow builds the web and Android artifacts, runs the rules/room/offline checks and retains CI build artifacts. Deployment and store publication stay with the owner.

The browser interface and guide are available in Russian and English. The localization suite starts the built website in a real browser, switches languages and verifies that players with different language preferences can share a room.
