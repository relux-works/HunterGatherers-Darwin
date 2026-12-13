# Native Apple shared tables

The SwiftUI app runs on iOS 17+ and macOS 14+. **Shared table** connects Apple, web and Android players to the same authoritative Node game server. **Hot-seat** uses the original Swift rules and Relux game loop offline. **SharePlay** and the **Classic Apple relay** continue to use their original Apple multiplayer protocol.

## First run on a Mac

Install Xcode 26 or newer with Swift 6.2+, its Command Line Tools, and an iOS Simulator runtime via Xcode Settings → Components. Install Git, Python 3 and Node.js 22+. Select the intended Xcode in Settings → Locations. From the repository root:

```sh
.scripts/apple/install-tools.sh
export PATH="$PWD/.temp/apple/tools:$PATH"
.scripts/apple/check-mac.sh preflight
.scripts/apple/check-mac.sh ios-build
open TundraClans.xcodeproj
```

Select **app-ios**, choose an iOS simulator and press Run. The **app-macos** scheme opens the desktop app. The canonical manifest uses the in-repository Swift packages plus public remote dependencies, including the original OrderedIDSet 1.5.0 and compatible Swift Collections 1.1.4. No private vendor checkout is needed to generate a clean project. Existing `.packages-*` worktrees and the owner's prior edits stay on disk. Keep local-only library experiments in their own checkout and apply an Xcode package override there when explicitly needed. The setup script builds upstream XcodeGen 2.44.1 and xcgen 0.2.0 into project scratch. It never uses `xcgen fetch`. The build wrapper resolves the public SSH dependency declared by an older vendor package over HTTPS for that invocation.

Keep the installed `SettingPresets/` directory beside `xcodegen` when moving the tools. It supplies platform settings and the Debug and Release defaults used by Xcode.

The app links LiveKit Swift 2.21.0. Its WebRTC and FFI binary frameworks download on first package resolution. A network connection is required to resolve dependencies and access online tables; an already installed local game runs offline. Full SharePlay on a physical signed device requires the project owner’s team and the Group Activities entitlement. The shared-room host, gameplay, chat and approved audio token service run independently of an Apple ID or FaceTime.

## Verify the app

```sh
.scripts/apple/check-mac.sh macos
.scripts/apple/check-mac.sh ios-test
```

The simulator command selects an installed iPhone device type/runtime, creates a fresh simulator solely for this run and removes only that simulator at exit. An optional existing simulator UUID selects a template; its apps and data are untouched. A loopback Node fixture admits a real browser player. Its simulator-facing URL uses the unqualified `localhost` name while the server binds only to loopback. This avoids an IP-address ATS exception on iOS 17+ and macOS 14+; remote servers still require HTTPS. [Apple ATS documentation](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking). The native UI test opens the shared table through the normal menu, starts a two-player match, places a tile, passes, relaunches the app and restores the original seat at the next player's turn. The original Apple tests also run. Results live in `.temp/apple/ui.*/AppleTests.xcresult` and `RoomUI.xcresult`. The manual **Native Apple game** GitHub Actions workflow runs the same commands on a Mac runner without store credentials.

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

The native client bundles the original classic skins and 97 northern paintings exported from the original portable renderer. To regenerate only the latter, run `npm ci` and `npx playwright install chromium` inside `Portable`, then `node .scripts/apple/render-tundra-art.mjs` from the root. The native camp banner contains the same project-owned landscape as the portable opening screen. The field guide and shared table support English and Russian; Settings can override the device language.

## Invitations, chat and voice

Share the public HTTPS invitation from a room. On Apple, paste it into Join room → Paste an invitation. The registered native scheme also accepts `tundraclans://join?server=<percent-encoded-HTTPS-origin>&room=<code>`. Universal-link association for an owner-selected public domain requires the corresponding AASA file and app entitlement at deployment. An invitation fills the join form and never copies a seat credential. An optional Group Activity carries the same public rendezvous information through FaceTime. The server continues to own the match. The legacy Apple-only SharePlay activity remains separate.

Campfire supports text, board pins, reactions, replies and retry of a durably prepared message. The last confirmed table and recent transcript remain readable after network loss. A seat is written in the app sandbox before admission and retained through ambiguous network failures. On iOS its file uses protected storage and is excluded from backup; voice grants are transient. Unconfirmed gameplay actions cannot advance the table offline.

Voice requires the shared server's LiveKit configuration. Joining is an explicit action and initially listens only. On the first attempt to speak, the system asks for microphone permission. Granting access leaves the microphone off until a fresh tap or press; releasing push-to-talk while a prompt is pending never starts recording. If a hosted table becomes unreachable or changes authority, voice disconnects and must be joined again. A self-hosted server on the local network may trigger the separate Local Network access prompt. The microphone is published only on a second explicit action or while holding the talk control. Leaving or backgrounding disconnects audio. A linked FaceTime invitation uses the FaceTime call and suppresses separate LiveKit voice. For physical acceptance, verify grant denial on an unconfigured server, microphone permission denial and retry, headset changes, background/foreground transitions, and sound in both directions between Apple and a web or Android peer.

## Game-window captures

The manual **Native Apple game** workflow also launches the real desktop game in a separate sandbox on a fresh macOS runner. Its local UI tests start a two-player game, finish one hot-seat turn and open Settings and Chronicle on both macOS and iOS. The iOS shared-table test captures setup, board and a confirmed chat message in its disposable simulator.

Download the **native-apple-game-windows** artifact for named PNGs of the app windows. Captures completed before a later failure remain available. On a Mac, `.scripts/apple/check-mac.sh ios-test` retains those same iOS PNGs under `.temp/apple/ui.*/windows/`. The `macos-visual` command requires a fresh GitHub-hosted macOS runner and a dedicated QA bundle identifier.
