# Tundra Clans · Hunters & Gatherers

**[Играть на вебе и Android / Web and Android](Portable/README.md)**

Tundra Clans is a northern tile-laying game for two to five people. The portable web, PWA and Android clients offer local play on one device, online rooms, resumable games and two rulesets. HG Classic preserves the project's original game and tile skins. Tundra Clans adds winter camps and its own art direction. The native Swift app joins the same shared tables on Apple platforms and keeps its original local game loop.

Для запуска на компьютере выполните команды ниже и откройте `http://localhost:8080/`. Инструкции по установке PWA, сборке APK и запуску сетевых комнат находятся в [руководстве для веба и Android](Portable/README.md).

```sh
cd Portable
npm run build
npm start
```

The [portable guide](Portable/README.md) includes installable test and release artifact paths, the self-contained server archive, offline verification and Android signing details. Hosting is self-managed. Public hosting, store signing and the public source license are pending owner setup. Font licenses ship with the assets.

### Table communication in 0.2.0

A shared room now includes ordered chat, one-hop replies, quick reactions and links to placed tiles, independent of turn ownership. Voice-enabled hosts can offer a listen-first LiveKit table with explicit microphone controls. The self-contained Node host includes the same protocol and deployment files as the source tree. Public DNS, HTTPS, the optional SFU, production signing and public licensing remain operator decisions. [Host a game and voice service](Portable/TABLE-SERVER.md) · [Native room protocol](Portable/TABLE-PROTOCOL.md).

### Optional three-client check

On Linux or macOS 14+, with Node 22+, Swift 6+, Python 3, Android Platform Tools and a running local adb server, select one dedicated device with the `.onlineqa` app and its instrumentation already installed. The QA app must be idle and have no retained online seat. Run these commands from the repository root.

```sh
(cd Portable && npm ci && npx playwright install chromium)
node .scripts/mixed-table/run.mjs --serial emulator-5554
```

The check builds a fresh website and a small executable using the production Swift room actor. Chromium hosts the game, native Android plays the second turn and Swift restores its journal halfway through the third turn. It verifies six confirmed moves, a three-author exchange, an idempotent reply and a board pin. All traffic stays on literal loopback through a temporary, device-specific adb reverse. A private local adb server can be selected with `ADB_SERVER_SOCKET=tcp:127.0.0.1:PORT`. Results and screenshots go under `.temp/mixed-table/`. The QA app retains the test seat. Use its forget-room control before reusing the profile. Separate device tests cover SwiftUI and microphone behavior.

## Tools and release outputs

| Tool | Command and output |
| --- | --- |
| Node.js and Python | Run `npm run build` then `python3 scripts/package.py` from `Portable/` for the PWA and standalone host archives. [Web build and verification](Portable/README.md) |
| Android Gradle wrapper | From `Portable/android/`, `./gradlew :app:assembleQa :app:bundleRelease` produces the installable QA APK and release App Bundle under `app/build/outputs/`. [Native Android](Portable/android/README.md) |
| Swift, xcgen and Xcode | `.scripts/apple/check-mac.sh preflight` generates the Apple project and runs package tests. The macOS and iOS checks retain build and test outputs in `.temp/apple/`. [Apple build guide](Docs/11_Apple_Shared_Tables.md) |
| Apple seasonal vector artwork | `python3 .scripts/apple/atelier-assets.py` prepares `.temp/apple/Atelier.xcassets` from the supplied originals in `Portable/atelier`. Project generation runs it automatically. |
| Apple artwork geometry | `node .scripts/apple/painted-clues.mjs --check` verifies the bundled clue footprints used by the local and shared boards. [Regeneration and native checks](Docs/Apple_Painted_Clues.md) |
| Apple voice qualification | On Apple silicon, select **browser** in the manual native workflow to test the synthetic source and silence with the pinned Playwright shell. **voice** also verifies the native iPhone listener. After browser setup, run `.scripts/apple/check-mac.sh ios-voice` for the local simulator. [Setup, requirements and reported evidence](Docs/Apple_Voice_Qualification.md) |

The [outstanding release decisions](UNRESOLVED_QUESTIONS.md) cover licensing, public hostnames and store publishing.

## Notarized macOS download

Run `gh workflow run notarize-macos.yml --ref main` or choose **Notarize macOS** in GitHub Actions on main. Download **TundraClans-<commit>.zip** from the successful run. The workflow builds Release for Apple silicon and Intel, signs the app and embedded frameworks with Developer ID, and verifies the stapled ticket after extraction. The intermediate unsigned artifact is for job transfer only.

The dedicated signing runner uses the organization Actions secrets `MACOS_SIGN_P12` (base64), `MACOS_SIGN_P12_PASSWORD`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` (PEM or base64). It uses the local sandbox entitlements for network, audio and user-selected files. SharePlay and App Groups require separate provisioning. The workflow stores the ZIP in Actions and leaves publication to the owner.

## Native iOS and macOS

In the native camp, **Local game** starts a pass-and-play table for two to five people. **Continue saved game** resumes the original board, rules and clans. **Shared table** connects friends on Apple, web and Android through a public invitation link. Campfire chat works across platforms. On a voice-enabled host, everyone can join the call as a listener. The **Field guide** explains the rules. **More ways to play** opens the original Apple-only SharePlay and relay options. [Canonical source repository](https://github.com/relux-works/HunterGatherers-Darwin)

Drag the tile in hand onto a free edge of the landscape, or click or tap a neighboring square. The two arrows rotate it by 90° in either direction. A draft can be picked up again even when its edges do not match. Confirm beside the tile when it fits, then choose a role or pass. On Mac the window toolbar returns to camp or opens the Chronicle and table settings. The Field guide shows the installed Apple app version and build.

Install Xcode 26+ with the iOS Simulator runtime, Node 22+, Python 3 and Git. From the repository root:

```sh
.scripts/apple/install-tools.sh
export PATH="$PWD/.temp/apple/tools:$PATH"
.scripts/apple/check-mac.sh preflight
.scripts/apple/check-mac.sh ios-build
open TundraClans.xcodeproj
```

Choose the `app-ios` scheme and an iPhone simulator, or `app-macos` for the desktop app. The canonical manifest generates from the checked-in modules and public dependencies on a fresh checkout. The [Apple guide](Docs/11_Apple_Shared_Tables.md) covers native simulator gameplay tests, Linux room verification, signing, physical microphone checks, and FaceTime testing for Apple-only games.

## 🧪 Testing

The `Modules/HunterGatherersCore` Swift package tests the core engine in `Tests/` and the game loop in `GameLoopTests/`. The `app-ios` scheme uses the shared plan `TundraClans.xctestplan` (linked in `TundraClans.xcodeprojless`). For the original test plan and the shared-table and local-window UI checks on a disposable simulator, run the following command after installing the generators.

```sh
.scripts/apple/check-mac.sh ios-test
```

Run `.scripts/apple/check-mac.sh ipad-test` for the separate iPad portrait-to-landscape game check. It uses a newly created simulator and exports the staged board and role step.

The manual **Native Apple game** workflow also launches a local macOS game under its own test bundle identifier. Named app-window PNGs are published in the **native-apple-game-windows** artifact when captured. See the [Apple guide](Docs/11_Apple_Shared_Tables.md) for output paths, keyboard shortcuts and physical-device checks.

---

For optimized Apple builds, run `.scripts/apple/check-mac.sh preflight` followed by `python3 .scripts/apple/optimized-build.py macos` or `python3 .scripts/apple/optimized-build.py iphoneos`. The manual workflow retains the verified universal Mac ZIP and the two SDK reports. Local outputs are under `.temp/apple/app-zips/` and `.temp/apple/optimized-results/`. [Apple build guide](Docs/11_Apple_Shared_Tables.md)

## 🎨 Tile Skins

Tile artwork ships as interchangeable **skins**. A skin is purely cosmetic — rules, topology, and
tile definition IDs are identical across skins — so each one is an asset-catalog namespace group
covering every tile definition ID in `Specs/tile_db_new.json` (97 today).

| Skin | Namespace | Look |
| --- | --- | --- |
| `Living Ink` | `TILES_ILLUSTRATED` | Muted woodcut illustration |
| `Woodcut` | `TILES_RASTER` | The same illustrated art, pre-rendered to PNG at 384/768/1152 pixels |
| `Northern paintings` | `TILES_TUNDRA` | The project’s original northern terrain, exported from the shared portable renderer |
| `Scout Marks` | `TILES_DEBUG_SVG1` | Flat diagram with edge-slot labels; useful for topology debugging |
| Amber Valley · Red Ochre · First Snow · Polar Night | `Atelier/summer` · `Atelier/ochre` · `Atelier/snow` · `Atelier/aurora` | Four original landscapes with matching clan figures and regional wildlife |

Choose **Table settings → Tile artwork** to switch skins or select the diagrammatic map. **HG Classic** can play either **Ancient Trails** (95 definitions) or **New Horizons** (97). Each save carries its original setup. Ancient Trails opens with **First Light**, an illustrated set for its own 95 tiles. Choose **Trail Map** to use the original diagrams. Its artwork preference is independent of New Horizons and Tundra Clans. `TileSkin` maps stored selections to the asset catalog.

### Raster comparison and asset tools

The Apple app builds matching 144-pixel Northern previews from the 432-pixel paintings. Zooming preserves the landmarks at either size. The original Northern thumbnail remains available if a rendition is missing. Both native targets run `.scripts/apple/northern-previews.py` during the normal build, for example `.scripts/apple/check-mac.sh macos`. The script uses Python 3 and macOS `sips`. Its images go into the built app's `NorthernPreviews` resources, with source fingerprints in DerivedData. Run `python3 .scripts/apple/test-northern-previews.py` on a Mac to check incremental rebuilds and downsampling with real artwork.

To compare scrolling on the same board, switch **Tile artwork** between **Living Ink** (SVG)
and **Woodcut** (PNG). The app remembers the artwork choice for each ruleset.
Raster rendering selects a discrete resolution using tile size, zoom, and display scale; the
maximum 1152-pixel level covers 4x zoom on a 3x screen. SVGs remain the authoring source.

After changing illustrated SVGs, regenerate and include the resulting raster assets:

```bash
# Requires rsvg-convert; install if missing: brew install librsvg
python3 .scripts/assets/rasterize_tiles.py
xcgen TundraClans.xcodeprojless
```

The generator uses Python 3 and `rsvg-convert` (generated with librsvg 2.62.3). Output goes to
`HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_RASTER`; temporary conversion files go to
`.temp/rasterize-tiles/`. The existing SVG import tool is documented below.
`TileSkinTests` checks database coverage and the decoded pixel dimensions of all three levels.

This experiment uses the system image cache. Initial PNG decoding/upload and memory pressure
can still cause hitches; it does not add asynchronous prewarming or a memory-budgeted cache.
Compare first-use and warmed scrolling on a physical device before drawing performance conclusions.
All 97 images decoded as RGBA at 384 pixels would occupy about 55 MiB; at 1152 pixels about
491 MiB, excluding other levels and rendering overhead. High-resolution assets are selected only
for enlarged tiles, but system cache residency must still be measured after zooming/panning.

### Adding a skin

1. Import the SVG folder as a new namespace group — this strips the trailing `(n)` suffixes that
   browsers add to duplicate downloads, so imageset names line up with tile definition IDs:
   ```bash
   .scripts/assets/import_tile_skin.py \
     ~/Downloads/<svg-folder> \
     HunterGatherers-iOS/App/Assets/Assets.xcassets/TILES_<NAME>
   ```
2. Add a `TileSkin` case pointing at that namespace.
3. Run the suite. `TileSkinTests.skinShipsAnImageForEveryTileDefinition` fails with the exact list of
   missing tiles — a missing imageset otherwise renders as a blank tile with no error at runtime.

---

## 📂 Project Structure

The codebase is organized into strict modules. Internal Swift packages live in `Modules/`. The XcodeGen manifest `TundraClans.xcodeprojless` links them and declares the public package versions.

```text
HunterGatherers-Darwin/
├── TundraClans.xcodeprojless    # Main Project Spec (JSON format)
├── Mintfile                     # Tooling versions (xcodegen, xcgen)
├── PROJECT_GUIDE.md             # Comprehensive Developer Guide (Human & AI)
├── .packages/                   # [Generated] Vendor Source Code (Relux, IoC, etc.)
├── Modules/                     # Internal Domain Packages (Monorepo)
│   ├── HunterGatherersCore/     # Game Engine & Loop
│   │   ├── Sources/             # Pure Logic (Topology, Scoring)
│   │   └── GameLoopSources/     # Relux State, Sagas, Actions
│   └── ActionLog/               # UI HUD for Logging System
├── HunterGatherers-iOS/         # Application Target
│   ├── App/                     # Composition Root (DI, Startup)
│   └── UI/                      # SwiftUI Views (GameBoard, HUD)
└── Specs/
    ├── Tiles/                   # Source of Truth (YAML definitions)
    └── tile_db.json             # Generated DB (via yml2json.py)
```

> **Developer Note:** For detailed instructions on workflow, architecture, and coding standards, strictly refer to [PROJECT_GUIDE.md](PROJECT_GUIDE.md). This file is the primary reference for both human developers and AI agents.

---

## 🏗 Architecture & Tech Stack

We utilize the **Darwin Relux** ecosystem to ensure thread-safe, deterministic state management.

| Component | Library | Purpose |
| :--- | :--- | :--- |
| **State Management** | `DarwinRelux` | Core UDF architecture (Store, Sagas, Reducers). |
| **UI Bindings** | `SwiftUIRelux` | Connecting SwiftUI Views to Relux State. |
| **Navigation** | `ReluxRouter` | Routing Logic (Menu $\to$ Game $\to$ Results). |
| **Dependency Injection** | `SwiftIoC` | Asynchronous service resolution. |
| **Data Structures** | `SwiftCollections` | `OrderedDictionary` for deterministic game state. |

## 📚 Documentation Reference

For deep dives into specific systems, refer to the internal documentation:

1.  **[System Design Document (SDD v2.3)](Docs/1_HunterGatherers_System_Design_Document_Mechanics_And_Logic.md):** Mechanics, Rules, and Data Models.
2.  **[Technical Architecture Document (TAD v2.2)](Docs/2_HunterGatherers_Technical_Architecture_Document_Core_Engine.md):** Algorithms and Abstract Patterns.
3.  **[Technical Stack Document (TSD)](Docs/3_HunterGatherers_Darwin_Technical_Stack_Document_Implementation_Specification.md):** Concrete Swift implementation details.
4.  **[UI/UX Specification (v4.1)](Docs/4_HunterGatherers_Darwin_UI-UX_Interaction_And_Rendering_Specification.md):** Rendering pipeline, Coordinate systems, and Input handling.
5.  **[Project Context (Context)](Docs/5_HunterGatherers_Darwin_Project_Context.md):** Project history, goals, and legacy constraints.
6.  **[Vector Art & Topology Spec](Docs/6_HunterGatherers_Vector_Art_And_Topology_Specification.md):** Detailed breakdown of asset layers and logical connectivity rules.
7.  **[Multiplayer Architecture RFC](Docs/7_HunterGatherers_Darwin_Multiplayer_Architecture_RFC.md):** SharePlay-first transport abstraction, command log sync, resync strategy.
8.  **[Manual QA Scripts](Docs/QATests):** Step-by-step real-device checks for high-risk scenarios (e.g. SharePlay reconnect/resync).
