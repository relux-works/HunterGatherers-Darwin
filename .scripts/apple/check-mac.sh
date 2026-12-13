#!/usr/bin/env bash
# Build the existing Apple targets and run the cross-platform-room UI in an explicitly selected simulator.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
cd "$root"
mode=${1:-preflight}
usage(){ echo "Usage: .scripts/apple/check-mac.sh preflight | macos | macos-visual | ios-build | ios-test [template-iPhone-UUID] | ios-voice [template-iPhone-UUID] | ipad-test [template-iPad-UUID]" >&2; exit 2; }
case "$mode" in preflight|macos|macos-visual|ios-build) [[ $# -le 1 ]] || usage ;; ios-test|ios-voice|ipad-test) [[ $# -le 2 ]] || usage ;; *) usage ;; esac
if [[ $mode == macos-visual ]]; then
    [[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted && ${RUNNER_OS:-} == macOS ]] || {
        echo "Desktop visual tests require a disposable GitHub-hosted macOS runner." >&2; exit 2
    }
    [[ ! -e "$HOME/Library/Containers/org.tundraclans.visual.app-macos" ]] || {
        echo "The dedicated visual-test sandbox already exists. Select a fresh runner." >&2; exit 2
    }
fi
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
if [[ $mode != ios-voice ]]; then
    swift test --package-path Modules/TundraRoomKit --scratch-path "$root/.temp/apple/roomkit-build"
    swift test --package-path Modules/HunterGatherersCore --scratch-path "$root/.temp/apple/core-build"
fi
if [[ $mode == preflight ]]; then exit 0; fi
if [[ $mode == ios-voice ]]; then
    node --test .scripts/apple/test-voice-browser.mjs
    python3 -B .scripts/apple/test-voice-diagnostics.py
fi
[[ $(uname -s) == Darwin ]] || { echo "The Apple build steps require macOS and Xcode." >&2; exit 1; }
scratch="$root/.temp/apple"
derived="$scratch/DerivedData"
if [[ $mode == macos-visual ]]; then derived="$scratch/MacVisualDerivedData"; fi
if [[ $mode == ios-build ]]; then derived="$scratch/SimulatorBuild"; fi
base=(xcodebuild -project "$root/TundraClans.xcodeproj" -configuration Debug -scmProvider system -clonedSourcePackagesDirPath "$scratch/SourcePackages" -derivedDataPath "$derived")
window_test() {
    local group=$1 result=$2 status=0 export_status=0
    shift 2
    "$@" -parallel-testing-enabled NO -resultBundlePath "$result" test || status=$?
    if [[ $group == *-shared && -f $fixture/server.log ]]; then
        sed -n '/^Shared UI confirmation {/p' "$fixture/server.log"
    fi
    if [[ -d $result ]]; then
        python3 "$root/.scripts/apple/export-windows.py" "$result" "$fixture/windows" "$group" "$status" || export_status=$?
    else
        export_status=1
    fi
    if (( status != 0 )); then return "$status"; fi
    return "$export_status"
}
start_table_fixture() {
   node "$root/.scripts/apple/ui-server.mjs" "$fixture" > "$fixture/server.log" 2>&1 &
   fixture_pid=$!
   for ((i=0;i<80;i++)); do [[ -s "$fixture/server-url" ]] && break; kill -0 "$fixture_pid"; sleep 0.1; done
   [[ -s "$fixture/server-url" ]]
   endpoint=$(cat "$fixture/server-url")
}

case "$mode" in
 macos) "${base[@]}" -scheme app-macos -destination 'platform=macOS' build ;;
 macos-visual)
   fixture=$(mktemp -d "$scratch/ui.XXXXXX")
   fixture_pid=''
   trap 'if [[ -n $fixture_pid ]]; then kill "$fixture_pid" 2>/dev/null || true; fi' EXIT
   start_table_fixture
   suite_status=0
   mac_ui=("${base[@]}" -scheme app-macos-visual -destination 'platform=macOS' PROJECT_BUNDLE_ID_BASE=org.tundraclans.visual)
   window_test macos-local "$fixture/MacWindows.xcresult" "${mac_ui[@]}" \
       -only-testing:app-macos-visual-tests/VisualLocalWindowTests || suite_status=$?
   window_test macos-gesture "$fixture/MacPlacement.xcresult" "${mac_ui[@]}" \
       -only-testing:app-macos-visual-tests/NativeTilePlacementUITests || suite_status=$?
   window_test macos-shared "$fixture/MacShared.xcresult" "${mac_ui[@]}" \
       -only-testing:app-macos-visual-tests/SharedTableUITests "TUNDRA_APPLE_TEST_SERVER=$endpoint" || suite_status=$?
   exit "$suite_status"
   ;;
 ios-build) "${base[@]}" -scheme app-ios -destination 'generic/platform=iOS Simulator' CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= build ;;
 ios-test|ios-voice|ipad-test)
   family=iPhone
   if [[ $mode == ipad-test ]]; then family=iPad; fi
   template=${2:-}
   if [[ -n $template ]]; then [[ $template =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] || usage; fi
   fixture=$(mktemp -d "$scratch/ui.XXXXXX")
   xcrun simctl list devices available -j > "$fixture/devices.json"
   python3 - "$fixture/devices.json" "$template" "$family" <<'PYDEVICE' > "$fixture/template"
import json,re,sys
family = sys.argv[3]
entries = [(runtime,device) for runtime,devices in json.load(open(sys.argv[1]))["devices"].items()
           for device in devices if "iOS-" in runtime and device.get("isAvailable", True)
           and family in device.get("deviceTypeIdentifier", "")
           and (not sys.argv[2] or device["udid"].upper()==sys.argv[2].upper())]
if not entries: sys.exit(f"Install an iOS runtime and create an available {family} simulator in Xcode.")
if family == "iPad":
    # The simulation type and runtime are templates only. Never boot or reset the template.
    entries.sort(key=lambda entry: tuple(map(int, re.findall(r"\d+", entry[0].split("iOS-")[-1]))))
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
   trap 'exit 143' TERM
   trap 'exit 130' INT
   if [[ $mode == ipad-test ]]; then
       window_test ipad-local "$fixture/IPadWindows.xcresult" "${base[@]}" -scheme app-ios-shared-table -destination "id=$serial" \
           -destination-timeout 120 -test-timeouts-enabled YES -maximum-test-execution-time-allowance 240 \
           -only-testing:app-ios-room-ui-tests/IPadRotationUITests TUNDRA_VISUAL_CONTEXT=disposable-ipad
       exit
   fi
   if [[ $mode == ios-voice || ${TUNDRA_QUALIFY_VOICE:-0} == 1 ]]; then
       python3 "$root/.scripts/apple/voice-check.py" build-for-testing "${base[@]:1}" \
           -scheme apple-voice-qualification -destination "id=$serial"
       if [[ $mode == ios-voice ]]; then
           python3 "$root/.scripts/apple/voice-check.py" simulator --scratch "$fixture" --simulator "$serial"
           exit
       fi
   fi
   start_table_fixture
   suite_status=0
   "${base[@]}" -scheme app-ios -testPlan TundraClans -destination "id=$serial" -resultBundlePath "$fixture/AppleTests.xcresult" test || suite_status=$?
   window_test ios-shared "$fixture/RoomUI.xcresult" "${base[@]}" -scheme app-ios-shared-table -destination "id=$serial" \
       -only-testing:app-ios-room-ui-tests/SharedTableUITests "TUNDRA_APPLE_TEST_SERVER=$endpoint" || suite_status=$?
   window_test ios-local "$fixture/LocalWindows.xcresult" "${base[@]}" -scheme app-ios-shared-table -destination "id=$serial" \
       -only-testing:app-ios-room-ui-tests/VisualLocalWindowTests TUNDRA_VISUAL_CONTEXT=disposable-simulator || suite_status=$?
   window_test ios-gesture "$fixture/LocalPlacement.xcresult" "${base[@]}" -scheme app-ios-shared-table -destination "id=$serial" \
       -only-testing:app-ios-room-ui-tests/NativeTilePlacementUITests TUNDRA_VISUAL_CONTEXT=disposable-simulator || suite_status=$?
   if [[ $suite_status == 0 && ${TUNDRA_QUALIFY_VOICE:-0} == 1 ]]; then
       python3 "$root/.scripts/apple/voice-check.py" simulator --scratch "$fixture" --simulator "$serial" || suite_status=$?
   fi
   exit "$suite_status"
   ;;
esac
