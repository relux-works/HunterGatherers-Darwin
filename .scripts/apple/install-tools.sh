#!/usr/bin/env bash
# Install the two generators from the same upstream revisions as the Mintfile, into user-owned scratch.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
dest=${1:-"$root/.temp/apple/tools"}
mkdir -p "$dest" "$root/.temp/apple"
dest=$(cd "$dest" && pwd -P)
build=$(mktemp -d "$root/.temp/apple/tools-build.XXXXXX")
trap 'rm -rf -- "$build"' EXIT
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf GIT_CONFIG_VALUE_0=git@github.com:
install_tool() {
    local product=$1 url=$2 commit=$3 repo="$build/$1"
    git init --quiet "$repo"
    git -C "$repo" fetch --quiet --depth=1 "$url" "$commit"
    git -C "$repo" checkout --quiet --detach FETCH_HEAD
    test "$(git -C "$repo" rev-parse HEAD)" = "$commit"
    swift build --package-path "$repo" --scratch-path "$repo/.build" -c release -j 3 --product "$product"
    local bin
    bin=$(swift build --package-path "$repo" --scratch-path "$repo/.build" -c release --show-bin-path)
    if [[ $product == xcodegen ]]; then
        # XcodeGen loads these YAML presets at run time, including the Debug architecture settings.
        mkdir -p "$dest/SettingPresets"
        cp -R "$repo/SettingPresets/." "$dest/SettingPresets/"
    fi
    install -m 755 "$bin/$product" "$dest/$product"
}
install_tool xcodegen https://github.com/yonaskolb/XcodeGen.git 21ac9944b0ab546a07422dbed86f33dd2ebd76f8
install_tool xcgen https://github.com/ivalx1s/xcgen.git 4db0167681e2281bf86b95564be2e95c44fcc201
printf 'Generators installed in %s\n' "$dest"
