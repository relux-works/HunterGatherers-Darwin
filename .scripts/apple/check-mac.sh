#!/usr/bin/env bash
# Build the existing Apple targets and run the cross-platform-room UI in an explicitly selected simulator.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
cd "$root"
mode=${1:-preflight}
usage(){ echo "Usage: .scripts/apple/check-mac.sh preflight | macos | ios-build | ios-test [template-simulator-UUID]" >&2; exit 2; }
case "$mode" in preflight|macos|ios-build) [[ $# -le 1 ]] || usage ;; ios-test) [[ $# -le 2 ]] || usage ;; *) usage ;; esac
for tool in xcgen xcodegen node swift; do command -v "$tool" >/dev/null || { echo "Missing $tool (see Docs/11_Apple_Shared_Tables.md)" >&2; exit 1; }; done
mkdir -p "$root/.temp/apple"
# A vendor's released Package.swift still uses a git@github.com URL for public Swift Collections.
# Resolve that URL via HTTPS for this command tree, without changing user git configuration.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf GIT_CONFIG_VALUE_0=git@github.com:
generation_log="$root/.temp/apple/generate.log"
xcgen TundraClans.xcodeprojless 2>&1 | tee "$generation_log"
if grep -Eq '^(No "[^"]+" settings found|Error parsing "[^"]+" settings)$' "$generation_log"; then
    echo "XcodeGen could not load its build-setting presets. Reinstall the generators with .scripts/apple/install-tools.sh and use that installation on PATH." >&2
    exit 1
fi
swift test --package-path Modules/TundraRoomKit --scratch-path "$root/.temp/apple/roomkit-build"
swift test --package-path Modules/HunterGatherersCore --scratch-path "$root/.temp/apple/core-build"
if [[ $mode == preflight ]]; then exit 0; fi
[[ $(uname -s) == Darwin ]] || { echo "The Apple build steps require macOS and Xcode." >&2; exit 1; }
scratch="$root/.temp/apple"
base=(xcodebuild -project "$root/TundraClans.xcodeproj" -configuration Debug -scmProvider system -clonedSourcePackagesDirPath "$scratch/SourcePackages" -derivedDataPath "$scratch/DerivedData")
case "$mode" in
 macos) "${base[@]}" -scheme app-macos -destination 'platform=macOS' build ;;
 ios-build) "${base[@]}" -scheme app-ios -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build ;;
 ios-test)
   template=${2:-}
   if [[ -n $template ]]; then [[ $template =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] || usage; fi
   fixture=$(mktemp -d "$scratch/ui.XXXXXX")
   xcrun simctl list devices available -j > "$fixture/devices.json"
   python3 - "$fixture/devices.json" "$template" <<'PYDEVICE' > "$fixture/template"
import json,sys
entries = [(runtime,device) for runtime,devices in json.load(open(sys.argv[1]))["devices"].items()
           for device in devices if "iOS-" in runtime and device.get("isAvailable", True)
           and "iPhone" in device.get("deviceTypeIdentifier", "")
           and (not sys.argv[2] or device["udid"].upper()==sys.argv[2].upper())]
if not entries: sys.exit("Install an iOS runtime and create an available iPhone simulator in Xcode.")
runtime, device = entries[-1]
print(runtime); print(device["deviceTypeIdentifier"])
PYDEVICE
   runtime=$(sed -n '1p' "$fixture/template")
   device_type=$(sed -n '2p' "$fixture/template")
   serial=$(xcrun simctl create "Tundra Clans QA $(basename "$fixture")" "$device_type" "$runtime")
   fixture_pid=''
   cleanup() {
     if [[ -n $fixture_pid ]]; then kill "$fixture_pid" 2>/dev/null || true; fi
     xcrun simctl shutdown "$serial" >/dev/null 2>&1 || true
     xcrun simctl delete "$serial" >/dev/null
   }
   trap cleanup EXIT
   node "$root/.scripts/apple/ui-server.mjs" "$fixture" > "$fixture/server.log" 2>&1 &
   fixture_pid=$!
   for ((i=0;i<80;i++)); do [[ -s "$fixture/server-url" ]] && break; kill -0 "$fixture_pid"; sleep 0.1; done
   [[ -s "$fixture/server-url" ]]
   endpoint=$(cat "$fixture/server-url")
   "${base[@]}" -scheme app-ios -testPlan TundraClans -destination "id=$serial" -resultBundlePath "$fixture/AppleTests.xcresult" test
   "${base[@]}" -scheme app-ios-shared-table -destination "id=$serial" -parallel-testing-enabled NO -resultBundlePath "$fixture/RoomUI.xcresult" "TUNDRA_APPLE_TEST_SERVER=$endpoint" test
   ;;
esac
