# Native Apple game

The SwiftUI app runs on iOS 17+ and macOS 14+. **Local game** uses the original Swift rules and Relux game loop offline. **Shared table** connects Apple, web and Android players through the same Node game server. **More ways to play** keeps the original Apple-only SharePlay and relay sessions available.

## At camp and on the board

Pick **Tundra Clans** for the 97-tile northern game with winter camps. **HG Classic** offers New Horizons (97) and Ancient Trails (95). With **HG Classic → Ancient Trails**, choose **First Light** (illustrated) or **Trail Map** (original diagrams) in local setup or **Table settings → Tile artwork**. That choice follows the 95-tile catalog when a saved game resumes, independently of the 97-tile styles. A tile without its painting uses its original map geometry. Local setup lets each clan choose a name, color and emblem. **Camp** returns to the opening screen. **Continue saved game** restores the table and move history, including saves made before clan names and emblems were recorded. Starting another local game asks before replacing an existing one.

### Place a tile

1. Drag the illustrated tile from your hand to an empty square sharing an edge with the landscape. Tapping or clicking the square also stages it. The two arrows by the hand or by the draft turn it 90° left or right. Dropping preserves the position and angle you chose.
2. If the edges differ, turn the draft in place or drag it to another neighbor. Some squares cannot take that tile in any orientation. The cross returns it to your hand. When every shared edge matches, press the checkmark beside the tile. On a shared table, the server confirms the move.
3. Choose an available role at the relevant part of the tile. The round symbols represent the gatherer’s basket, the fisher’s rod, the hunter’s tracks and a hut. Several arms of a lake or separate meadows can offer the same role. Inspect the marked site before choosing. Local turns can finish with the site choice itself. On a mixed table, confirm the selected role. **Pass** ends this step with your pieces still in reserve.

**Chronicle** records placements and scoring. **Table settings** controls artwork, recent-move highlights, automatic camera focus and turn feedback. Supported devices also offer haptics and turn alerts. Camp **Settings** selects the language. At the bottom of the **Field guide**, the version and build identify the installed Apple app.

### Mac controls

The active local board uses the native window toolbar. **Camp** preserves the current local game, **Chronicle** opens its history, and **Settings** opens table preferences. The **Clans** sidebar shows each player's score and available pieces. Reopen it from the toolbar or the **View** menu. On iPhone, the clans button opens the corresponding sheet.

| Shortcut | Local table action |
| --- | --- |
| ⌘N at camp | Open local setup |
| ⌥⌘→ | Select the next available placement without turning the tile |
| ⌥⌘R / ⇧⌥⌘R | Rotate right / left |
| ⌘Return | Confirm a matching draft, or pass during the role step |
| ⌘Y / ⌥⌘S | Open Chronicle / show or hide the clans sidebar |
| ⌘+ or ⌘= / ⌘− / ⌘0 | Zoom in / zoom out / reset the map view |
| Arrow keys with the map focused | Pan the map |

**Help** opens the Field guide in its own window. The Mac Dock icon uses the project's northern mark. Its checked-in sources are `Portable/icons/mark.svg` and the Mac size slots in `HunterGatherers-iOS/App/Assets/Assets.xcassets/AppIcon.appiconset`. The iPhone icon uses the original illustration in the same catalog. To regenerate the Mac PNGs with Node and Playwright installed, run `node .scripts/apple/render-mac-icon.mjs` from the repository root. Packaging checks the generated icon declaration and compiled `AppIcon.icns` in the Mac app bundle.

For developer diagnostics, build Debug and enable the Xcode scheme environment variable `TUNDRA_DEVELOPER_TOOLS=1` before launch. The developer controls and per-match diagnostic capture are opt-in. The ordinary Chronicle and original tile artwork are available in normal play.

## First run on a Mac

Install Xcode 26 or newer with Swift 6.2+, its Command Line Tools, and an iOS Simulator runtime via Xcode Settings → Components. Install Git, Python 3 and Node.js 22+. Select the intended Xcode in Settings → Locations. Start from the [canonical repository](https://github.com/relux-works/HunterGatherers-Darwin).

```sh
git clone https://github.com/relux-works/HunterGatherers-Darwin.git
cd HunterGatherers-Darwin
.scripts/apple/install-tools.sh
export PATH="$PWD/.temp/apple/tools:$PATH"
.scripts/apple/check-mac.sh preflight
.scripts/apple/check-mac.sh ios-build
open TundraClans.xcodeproj
```

Select **app-ios**, choose an iOS simulator and press Run. The **app-macos** scheme runs the desktop game on My Mac. To launch the locally built Debug app from Terminal, run `.scripts/apple/check-mac.sh macos` followed by `open .temp/apple/DerivedData/Build/Products/Debug/TundraClans.app`. The canonical manifest uses the in-repository Swift packages plus public remote dependencies, including the original OrderedIDSet 1.5.0 and compatible Swift Collections 1.1.4. No private vendor checkout is needed to generate a clean project. Existing `.packages-*` worktrees and the owner's prior edits stay on disk. Keep local-only library experiments in their own checkout and apply an Xcode package override there when explicitly needed. The setup script builds upstream XcodeGen 2.44.1 and xcgen 0.2.0 into project scratch. It never uses `xcgen fetch`. The build wrapper resolves the public SSH dependency declared by an older vendor package over HTTPS for that invocation.

Keep the installed `SettingPresets/` directory beside `xcodegen` when moving the tools. It supplies platform settings and the Debug and Release defaults used by Xcode.

The app links LiveKit Swift 2.21.0. Its WebRTC and FFI binary frameworks download on first package resolution. Initial dependency resolution and shared tables require a network connection. An installed local game runs offline. Full SharePlay on a physical signed device requires the project owner’s team and the Group Activities entitlement. The shared-room host, gameplay, chat and approved audio token service run independently of an Apple ID or FaceTime.

## Verify the app

In **Native Apple game**, select **full** and choose the game host. The default `macos-26` runs gameplay on Apple silicon. Choose `macos-26-intel` to exercise the same Mac windows and iPhone/iPad simulations on Intel. The QA ZIP name identifies the included slices. On either host, the optimized checks require a universal Mac app (arm64 and x86_64) and an arm64 iPhoneOS build. The separate voice qualification always uses Apple silicon and must also pass for a full result. [GitHub-hosted runner architectures](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)

For a Sequoia compatibility run, choose `macos-15-intel`. The ordinary game job opens the real Mac app on macOS 15 using Xcode 26.3 and runs its iPhone and iPad simulations with that toolchain. This covers the older native presentation alongside the same turn, accessibility and save checks. Its optimized release and device builds continue to run on Tahoe Intel, and voice remains on Tahoe Apple silicon. This choice uses the existing three jobs. [Intel Sequoia Xcode and simulator inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md) · [Apple Xcode compatibility](https://developer.apple.com/xcode/system-requirements)

```sh
.scripts/apple/check-mac.sh macos
.scripts/apple/check-mac.sh ios-test
```

The `preflight` command regenerates `TundraClans.xcodeproj`, writes `.temp/apple/generate.log` and runs the room and game Swift package tests. `ios-build` builds the simulator app in `.temp/apple/SimulatorBuild/` without launching it. The simulator test command selects an installed iPhone device type/runtime, creates a fresh simulator solely for this run and removes only that simulator at exit. Supply an existing simulator UUID as the template to test on the same device type and runtime. A loopback Node fixture admits a real browser player. Its simulator-facing URL uses the unqualified `localhost` name while the server binds only to loopback. The loopback fixture uses the default App Transport Security settings on iOS 17+ and macOS 14+. Remote game servers use HTTPS. [Apple ATS documentation](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking). The native UI test opens the shared table through the normal menu, starts a two-player match, places a tile, passes, relaunches the app and restores the original seat at the next player's turn. The original Apple tests also run. Each run writes `AppleTests.xcresult`, `RoomUI.xcresult` and `LocalWindows.xcresult` under its own `.temp/apple/ui.*/` directory. The manual **Native Apple game** GitHub Actions workflow runs the same commands on a Mac runner without store credentials.

From a Linux or macOS checkout with Swift 6 and Node 22:

```sh
swift test --package-path Modules/HunterGatherersCore
swift test --package-path Modules/TundraRoomKit
mkdir -p .temp/apple-traces
node Portable/engine/tests/trace.mjs Specs/tile_db_new.json 42 2 hg-classic > .temp/apple-traces/classic.json
node Portable/engine/tests/trace.mjs Specs/tile_db_new.json 42 2 tundra-clans > .temp/apple-traces/tundra.json
swift run -c release --package-path Portable/engine/tests/oracle Compare \
  Specs/tile_db_new.json .temp/apple-traces/classic.json .temp/apple-traces/tundra.json
```

The native room suite starts the real Node service, plays against a JavaScript client, restores recorded positions, checks chat delivery and verifies a room-scoped voice grant. The full-game oracle independently replays the portable traces through the Swift saga, including every turn's score and inventory. Apple SDK compilation, device audio routes, FaceTime calls and retail signing require Xcode and Apple devices.

## Players, records and artwork

Choose the ruleset when creating a local or shared table. A versioned local save preserves the selected ruleset. Saves made before this schema open as **HG Classic**. Tundra Clans marks each player's first legal hut as a winter camp and awards one point per occupied orthogonal neighbor at final scoring. Shared rooms always display the authoritative table projection; the native client sends only a selected legal command against the acknowledged server revision. The original pure-Apple session retains its own authority on its own screen.

**Amber Valley**, **Red Ochre**, **First Snow** and **Polar Night** are optional illustrations for the 97-tile Tundra Clans and HG Classic New Horizons games. Open **Table settings → Tile artwork** in a local match, or **Field guide & settings → Appearance** at a shared table. Each settings panel previews the terrain and selected regional wildlife and remembers its selection for that ruleset. Figures keep their clan color and stand upright as the landscape turns. A marked winter camp in First Snow or Polar Night has its own illustrated frame.

The normal `xcgen TundraClans.xcodeprojless` command links the original SVGs in `Portable/atelier` into `.temp/apple/Atelier.xcassets` before generating the Xcode project. Xcode compiles the vector artwork into the Mac and iOS products. A pre-generated Xcode-project archive should include the generated catalog in that same relative location, with its source artwork or materialized links. Release verification checks all 481 seasonal resources, the 386 calibrated sites in `anchors.json`, and the corresponding `atelier-clues.json` source bytes. The local window exercise selects Polar Night during ordinary play, exports `macos-atelier-aurora.png` or `ios-atelier-aurora.png`, and restores the preceding selection.

The native client bundles the original classic skins and 97 northern paintings exported from the original portable renderer. To regenerate only the latter, run `npm ci` and `npx playwright install chromium` inside `Portable`, then `node .scripts/apple/render-tundra-art.mjs` from the root. The native camp banner contains the same project-owned landscape as the portable opening screen. The field guide and shared table support English and Russian; Settings can override the device language.

## Invitations, chat and voice

Share the public HTTPS invitation from a room. On Apple, paste it into Join room → Paste an invitation. The registered native scheme also accepts `tundraclans://join?server=<percent-encoded-HTTPS-origin>&room=<code>`. Universal-link association for an owner-selected public domain requires the corresponding AASA file and app entitlement at deployment. An invitation fills the join form and never copies a seat credential. Use **Share invitation** to send the same public link to friends on Apple, Android or the web. All joining players use the shared server for moves and Campfire chat. To start a standalone Apple-only game over FaceTime, choose **More ways to play → SharePlay** at camp.

Campfire supports text, board pins, reactions, replies and retry of a durably prepared message. The last confirmed table and recent transcript remain readable after network loss. A seat is written in the app sandbox before admission and retained through ambiguous network failures. On iOS its file uses protected storage and is excluded from backup; voice grants are transient. Unconfirmed gameplay actions cannot advance the table offline.

Voice requires the shared server's LiveKit configuration. Joining is an explicit action and initially listens only. On the first attempt to speak, the system asks for microphone permission. Granting access leaves the microphone off until a fresh tap or press; releasing push-to-talk while a prompt is pending never starts recording. If a hosted table becomes unreachable or changes authority, voice disconnects and must be joined again. A self-hosted server on the local network may trigger the separate Local Network access prompt. The microphone is published only on a second explicit action or while holding the talk control. Leaving or backgrounding disconnects audio. Every player in a shared room uses that host’s Campfire voice service. For physical acceptance, verify grant denial on an unconfigured server, microphone permission denial and retry, headset changes, background/foreground transitions, and sound in both directions between Apple and a web or Android peer.

The manual iPhone Simulator run also checks incoming synthetic browser audio through the production Apple voice client and verifies that the listener publishes no tracks. [Apple incoming voice qualification](Apple_Voice_Qualification.md)

## Game-window captures

The manual **Native Apple game** workflow also launches the real desktop game in a separate sandbox on a fresh macOS runner. Its local UI tests start a two-player game, finish one hot-seat turn and open Settings and Chronicle on both macOS and iOS. The separate gesture runs drag real drafts, rotate, cancel, reposition and confirm them. Shared-table runs exercise the native board against the loopback server and a protocol-compatible peer.

The Mac check also relaunches the same QA app in Russian, restores the recorded turn and opens its settings. The workflow uploads named PNGs from `.temp/apple/ui.*/windows/` in **native-apple-game-windows**. Completed captures remain available if a later step fails.

| Check | Result under its own `.temp/apple/ui.*/` directory | Named PNGs in `windows/` |
| --- | --- | --- |
| macOS local game | `MacWindows.xcresult` | `macos-home.png`, `macos-local-setup.png`, `macos-first-turn.png`, `macos-settings.png`, `macos-chronicle.png`, `macos-ru-home.png`, `macos-ru-restored.png`, `macos-ru-settings.png` |
| iOS local game | `LocalWindows.xcresult` | `ios-home.png`, `ios-local-setup.png`, `ios-first-turn.png`, `ios-settings.png`, `ios-chronicle.png` |
| macOS / iOS local tile gestures | `MacPlacement.xcresult` / `LocalPlacement.xcresult` | The staged draft, follower step, and the same Ancient Trails table in First Light and Trail Map on each platform |
| macOS / iOS shared table | `MacShared.xcresult` / `RoomUI.xcresult` | Shared setup, board, staged draft, follower step and confirmed chat |

On a Mac, run `.scripts/apple/check-mac.sh ios-test` to produce the simulator results and PNGs. The original iOS test plan writes `AppleTests.xcresult`. The workflow also uploads this bundle and `RoomUI.xcresult` in **native-apple-xcresults**. Its desktop command, `.scripts/apple/check-mac.sh macos-visual`, requires a fresh GitHub-hosted macOS runner and a dedicated app sandbox. For an ordinary desktop launch, build and run **app-macos** on My Mac as described above. Physical microphone routes, Apple-only SharePlay calls, App Groups on a signed device, notarization and store submission require their own checks.


If a Mac window test fails, its job log reports fixed categories from up to four Xcode crash reports, when available. `main` and `fault` show framework or known game areas. `first` is the first reported thread when Xcode does not identify a main thread. The exporter discards raw crash reports. Run `python3 -B .scripts/apple/test-mac-ui-diagnostics.py` to check the diagnostic boundaries.

## QA app downloads

The **Native Apple game** workflow produces separate QA ZIPs when each corresponding build and verification succeeds. The filenames include the architectures present in the executable. On an Apple silicon Mac, extract the archive that lists arm64, for example `Tundra-Clans-macOS-QA-arm64.zip`. The ordinary `TundraClans.app` uses its normal application identifier and can see that Mac user's existing local game. This ad-hoc-signed build has no Developer ID notarization. Xcode can run a locally built copy on My Mac.

The manual workflow also runs `.scripts/apple/check-mac.sh ipad-test`. It selects an iPad template from the newest installed iOS runtime that has one, creates a disposable simulator and deletes that simulator on exit. To select a particular installed tablet type and runtime, pass its template UUID as the second argument. The local match starts in portrait, stages a legal square, rotates to landscape, confirms the tile and passes. The check compares the staged coordinates and rotation across the orientation change and reads the actual clan’s placement in the Chronicle. Reproduce the iPhone checks independently with `ios-test`.

The tablet result is `.temp/apple/ui.*/IPadWindows.xcresult`. The app-only captures are `windows/ipad-portrait-draft.png`, `windows/ipad-landscape-draft.png` and `windows/ipad-landscape-follower.png` under that fixture. They appear in the existing **native-apple-game-windows** artifact.

The separate iOS Simulator ZIP, for example `Tundra-Clans-iOS-Simulator-QA-arm64.zip`, contains the standalone simulator app. Select a booted iPhone simulator with a matching architecture and run `xcrun simctl install SIMULATOR_UDID /absolute/path/to/TundraClans.app`. A physical iPhone requires a device build and its own signing.

To reproduce the files on a Mac, run `.scripts/apple/check-mac.sh macos` followed by `python3 .scripts/apple/package-app.py macos`. Use `.scripts/apple/check-mac.sh ios-build` and `python3 .scripts/apple/package-app.py simulator` for the iPhone Simulator ZIP. Both archives land in `.temp/apple/app-zips/`. Packaging verifies the original and extracted bundles, including code signatures, the executable's Mach-O platform, file contents, executable permissions and internal framework symlinks.

## Optimized Apple builds

The manual **Native Apple game** workflow includes a separate **Optimized Apple builds** job on a fresh macOS runner. To run it locally after installing the pinned project generators, use the following commands at the repository root.

```sh
.scripts/apple/check-mac.sh preflight
python3 .scripts/apple/test-optimized.py -v
python3 .scripts/apple/optimized-build.py macos
python3 .scripts/apple/optimized-build.py iphoneos
```

The Mac command builds the ordinary Release target for arm64 and x86_64 using the checked-in local sandbox entitlements and an ad-hoc signature. It checks every shipped Mach-O, including both native LiveKit frameworks, and verifies the extracted ZIP against the signed app. The archive is `.temp/apple/app-zips/Tundra-Clans-macOS-Optimized-arm64-x86_64.zip`. It is a local QA build without Developer ID distribution or notarization. Local sandbox entitlements provide microphone and network access. The production capability file remains the signing source for a normal configured Release build in Xcode. Apple describes how to validate both slices of a universal application. [Apple universal binary guide](https://developer.apple.com/documentation/apple-silicon/building-a-universal-macos-binary)

The generic iPhoneOS command uses an arm64 device destination and disables Xcode signing for that invocation. It verifies the real device SDK, iPhone and iPad family, deployed game catalogs, compiled paintings, overview textures and embedded framework architecture. Each command removes its temporary build products after verification. The workflow retains `.temp/apple/optimized-results/macos.json` and `.temp/apple/optimized-results/iphoneos.json` as **optimized-apple-verification**. A signed device archive, hardware execution, an Intel hardware run and distribution still require their own qualification.
