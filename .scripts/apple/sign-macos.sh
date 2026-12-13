#!/bin/bash
# Run only in the dedicated signing job on a disposable macOS runner.
set -euo pipefail
app=${1:?Expected TundraClans.app}
contents="$app/Contents"
test "$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")" = do.waio.hg.app-macos
test "$(plutil -extract CFBundleExecutable raw "$contents/Info.plist")" = TundraClans
test -s "$contents/Resources/Assets.car"
verify_universal() {
    local archs
    archs=$(lipo -archs "$1")
    if [[ "$archs" != "arm64 x86_64" && "$archs" != "x86_64 arm64" ]]; then
        echo "Expected a universal binary at $1, found $archs" >&2
        exit 1
    fi
}
verify_universal "$contents/MacOS/TundraClans"
for framework in "$contents"/Frameworks/*.framework; do
    binary=$(basename "$framework" .framework)
    verify_universal "$framework/$binary"
done

umask 077
work=$(mktemp -d "${RUNNER_TEMP:?}/sign.XXXXXXXX")
keychain="$work/distribution.keychain-db"
cleanup() {
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    rm -rf -- "$work"
}
trap cleanup EXIT
password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
# codesign resolves the identity through the user search list on hosted macOS.
security list-keychains -d user -s "$keychain"
security unlock-keychain -p "$password" "$keychain"
printf '%s' "${MACOS_SIGN_P12:?}" | base64 -D > "$work/cert.p12"
security import "$work/cert.p12" -k "$keychain" -P "${MACOS_SIGN_P12_PASSWORD:?}" -T /usr/bin/codesign
unset MACOS_SIGN_P12 MACOS_SIGN_P12_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
identity=$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/{print $2}')
if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
    echo "Expected exactly one valid Developer ID Application identity." >&2
    exit 1
fi
sign=(codesign --force --sign "$identity" --timestamp --options runtime)
for framework in "$contents"/Frameworks/*.framework; do
    "${sign[@]}" "$framework"
done
"${sign[@]}" --entitlements HunterGatherers-iOS/App/Configs/HunterGatherers-macOS-Local.entitlements "$app"
codesign --verify --deep --strict --all-architectures "$app"
