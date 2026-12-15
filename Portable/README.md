# Tundra Clans for web and Android

Tundra Clans is a tile-laying game for two to five people. Play around one screen or invite each player to an online room. This directory contains the browser/PWA client, authoritative game and communication server, and the Android project. The room API uses versioned replay records so clients can share one match across platforms.

## Board accessibility in 0.2.1

On the web, use the arrow keys to select a square or role and Enter to confirm. Keyboard focus follows the next turn action and returns to the saved game when you leave the board. Selected actions and rulesets follow your system palette in forced-colors mode.

On Android, the board’s accessibility actions let you choose the next legal cell, rotate a tile and read the next or previous placed tile. The board announces the current selection so you can inspect it before committing a move.

## Browser compatibility

Local play uses native JavaScript modules, modal dialogs, pointer events and canvas. Browser storage provides durable saves. Older capable browsers keep the map, keyboard and touch controls. The app shows recovery instructions if a required feature or module is unavailable. An installed copy can continue offline after its first successful cache download. To repeat the compatibility checks in Portable, run `npm run build` followed by `TUNDRA_TEST_DIST=../.temp/portable-dist node --test scripts/compatibility.test.mjs`.

## Place a tile

Drag the hand tile to an empty square next to the board, or click or tap the square. You can pick up the draft again. Rotate either way beside the hand or staged tile. The checkmark beside the tile becomes available only when all adjoining edges match. The X returns the draft to your hand. A staged tile stays on this device until you confirm.

On the action step, select the hunter, gatherer, fisher or hut at the feature you want. A shared water site offers **Fisher** and **Hut**. Point to or focus an available site to highlight its location, then confirm by the tile or choose **Pass**. **Show active tile** brings the camera back to your current draft or the latest placement. On a focused board, arrows cycle choices, R turns clockwise, Shift+R turns counterclockwise, Enter confirms and Escape returns the draft. Home fits the board. End centers the active tile.

## Seasonal tile artwork

In **Settings → Tile artwork**, choose Amber Valley, Red Ochre, First Snow or Polar Night for a New Horizons table. The swatches show the actual tile paintings. Tundra Clans and HG Classic each remember your choice. Friends can use different artwork at the same shared table. Ancient Trails keeps its two historical looks. The field guide shows the fish, animals, figures and signs for the selected series.

The seasonal SVGs and their original placement data are included in the offline installation. From `Portable/`, run `node scripts/atelier-clues.mjs --check` to validate the interactive marker geometry against the original scoring layers. [Cross-platform artwork contract](../Docs/Atelier_Artwork.md)

A full seasonal board can use a 48px overview of every tile from the same series while its detailed vectors decode. The hand, figures and camp frame keep access to the bounded decoding queue. The four overviews, one per series, add approximately 286 KB across the whole site. Check their source pixels with `node scripts/atelier-previews.mjs --check`.

## Northern tile detail

Tundra Clans uses the same 97 original northern designs on web, Android and Apple. Large tiles use 432px indexed paintings. The PWA’s overview uses a single 108px-per-tile sheet built from those paintings so rivers and wildlife remain in place through zoom. A missing detailed resource can fall back to the original 144px northern drawing. Game records, feature locations and scoring are independent of this artwork.

With Playwright Chromium installed in Portable, run `node ../.scripts/assets/render-northern-detail.mjs --check` to reproduce the checked-in assets. Use `--write` to regenerate the separate `TILES_TUNDRA_DETAIL` namespace. The normal web build checks the pixels in `Portable/northern-preview.png` against all 97 approved paintings, then copies the checked-in bytes into the offline cache beside `northern/`. After intentionally changing the paintings, run `node scripts/northern-preview.mjs --write` in Portable. Use `--check` to verify the overview. Regeneration keeps the original bytes whenever the pixels already match across compression-library versions.

## Ancient Trails artwork

Choose **HG Classic → Ancient Trails** to play the original 95 tiles in **First Light**. Forests, riverbanks, lake fish and animals are drawn from each tile’s original connections. Each fish silhouette counts once, including in schools of five. **Settings → HG Classic artwork → Trail Map** restores the historical diagrams. The two classic decks remember their artwork separately. Switching artwork leaves saved turns and scores intact.

To regenerate the illustrations with the pinned Playwright Chromium, run `npm ci` and `npx playwright install chromium` in Portable, then run `node ../.scripts/assets/first-light/render.mjs --check`. The `--write` option regenerates the 95 PNGs in the native `TILES_DAWN` catalog and their display anchors in `Specs/first_light_anchors.json`. Use `--sample /absolute/output/directory` for a 15-tile contact sheet. The web build bundles the checked-in pictures under `classic/first-light/`.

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

### Table conversation and voice

Open **Table talk** in the lobby or on the board to exchange messages, replies, quick reactions and links to placed tiles. Conversation is readable during an interruption. At a voice-enabled table, **Join and listen** connects without opening the microphone. Each player controls their microphone, push-to-talk, listening volume, participant levels and local mutes. The optional self-hosted LiveKit setup, privacy boundaries, storage limits and integration tests are in [Hosting table chat and voice](TABLE-SERVER.md).

The board keeps role buttons and placed figures clear of the symbols in the selected artwork. Woodcut and Living Ink share the same source drawings. Scout Marks, the northern artwork and First Light each have their own visual clue positions. Trail Map uses its terrain markers. The build copies the shared artwork geometry to `data/painted-clues.json` and includes it in the offline installation. [Artwork geometry](../Docs/Apple_Painted_Clues.md)

## Install and play offline

The static build may be served at a subpath, including on an HTTPS static host. Install the PWA through the browser's install action or Add to Home Screen. The first visit downloads a complete version with the engine, catalogs, fonts and tile artwork. Wait for the offline cache to finish before taking that device offline. The Android package includes the same assets on installation. Local games support offline play. Saved online rooms reopen with their last confirmed state and require a connection for moves. Browsers and operating systems control storage quotas and may clear site data.

The worker verifies each asset's build digest before activating an update. A previous client keeps using its installed version while that client is open. The next launch can adopt an already installed update. Local matches and rooms record their ruleset version.

## Android

Android is developed in `android/`. The [native Android client](android/README.md) compiles with Android SDK Platform 37.1 and Build Tools 37.0.0, preserves the `org.tundraclans.game` application ID, and targets API 36. See the [Android device verification guide](android/TESTING.md) and the Gradle wrapper in that directory for the Android build. Android release signing remains with the project owner.

## Verification

From this directory:

```sh
npm ci
npx playwright install chromium
npm run build
TUNDRA_TEST_DIST=../.temp/portable-dist node --test engine/tests/*.test.mjs scripts/rooms.test.mjs scripts/table.test.mjs scripts/locale.test.mjs
npm run test:offline
```

Room tests use independent clients, an ephemeral local server and isolated temporary room data. They exercise lobby transfer, turn validation, duplicate requests, reconnect and server restart. The browser test installs the real service worker under a nested URL, attempts an update containing a mismatched catalog, then cold-opens an invitation while offline and checks the rules engine and icons. Linux browser tests require Playwright's documented host libraries.

### Upgrade and rollback from 0.1.0

Stop the old Node host and back up the entire private room directory before installing 0.2.0. Use the same `ROOM_DATA_DIR` and hostname for the new host. Existing game records, seat credentials and classic rules retain their v1 formats. The server derives stable identities for older rooms and creates a separate chat file on first use. Old web clients can keep playing; new clients connected to an older host omit chat and voice. PWA updates install atomically when the browser can cache the complete release. Keep a last-known-good host archive. For a rollback, stop both writers and retain a copy of the complete current data directory. Test the previous host on a separate copy of the latest files first. The 0.1.0 server was verified to read a classic match advanced by 0.2.0 and ignores the chat archive. Use the pre-upgrade backup if a record cannot be replayed. Restoring a backup restores its checkpoint time; keep the latest snapshot for subsequent recovery.

## Materials

The portable renderer, interface and northern landscape are part of this project. The classic mode includes the project's original Scout Marks, Living Ink and Woodcut tile art. Font copyright notices and SIL Open Font License texts are included in `visuals/fonts/`. The repository's copyright notice applies to the project materials. The owner is selecting a public source license. Bundled LiveKit and its transitive dependencies carry their upstream license notices in `vendor/LiveKit-NOTICES.txt`.

## Distribution archives

After building the website, `python3 scripts/package.py` creates `tundra-clans-web.zip`, `tundra-clans-server.zip` and their SHA-256 manifest in `../.temp/portable-artifacts/`. The web ZIP can be extracted onto an HTTPS static host. The server ZIP includes the prebuilt website, the authoritative engine and a Node entry point. Extract it and run `node start.mjs`, then open `http://localhost:8080/`. No npm installation is required for either distribution.

## Release ownership

The web and Node archives can be hosted on infrastructure of the operator's choice. A public project location, stable HTTPS service and store listing are separate publishing steps. The Android owner signs the release artifacts with the project's distribution or upload key. Native iOS packaging, Apple signing and on-device Apple QA require an Apple build environment. The portable browser surface can be tested independently on Safari, Chrome and Firefox. Set `TUNDRA_BROWSER=webkit` or `firefox` for the offline integration test after installing that Playwright browser.

The GitHub Actions workflow builds the web and Android artifacts, runs the rules/room/offline checks and retains CI build artifacts. Deployment and store publication stay with the owner.

The browser interface and guide are available in Russian and English. The localization suite starts the built website in a real browser, switches languages and verifies that players with different language preferences can share a room.
