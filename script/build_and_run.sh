#!/usr/bin/env bash
set -euo pipefail

mode="${1:-run}"
case "$mode" in
    run|--build-only|--verify) ;;
    *)
        printf 'Usage: %s [--build-only|--verify]\n' "$0" >&2
        exit 2
        ;;
esac

cd "$(dirname "${BASH_SOURCE[0]}")/.."
root_dir="$PWD"
dist_dir="$root_dir/dist"
app_bundle="$dist_dir/MacWheels.app"
app_binary="$app_bundle/Contents/MacOS/MacWheels"

running_pid() {
    /bin/ps -ww -axo pid=,comm= | /usr/bin/awk -v binary="$app_binary" '
        { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "") }
        $0 == binary { print pid }
    '
}

swift build --configuration release --arch arm64 --product MacWheels
bin_dir="$(swift build --configuration release --arch arm64 --show-bin-path)"
/usr/bin/plutil -lint packaging/Info.plist
mkdir -p "$dist_dir"

if [[ -L "$app_bundle" || ( -e "$app_bundle" && ! -f "$app_binary" ) ]]; then
    printf 'Choose a different location for the existing item at %s before building.\n' "$app_bundle" >&2
    exit 1
fi

build_hash="$(/usr/bin/shasum -a 256 "$bin_dir/MacWheels" | /usr/bin/cut -d ' ' -f 1)"
receipt="$app_bundle/Contents/Resources/build.sha256"
if [[ ! -f "$receipt" || "$(cat "$receipt")" != "$build_hash" ]] || \
   ! cmp -s packaging/MacWheels.icns "$app_bundle/Contents/Resources/MacWheels.icns" || \
   ! cmp -s packaging/Info.plist "$app_bundle/Contents/Info.plist" || \
   ! /usr/bin/codesign --verify --strict "$app_bundle" 2>/dev/null; then
    if [[ -n "$(running_pid)" ]]; then
        printf 'Quit the running MacWheels app before rebuilding it.\n' >&2
        exit 1
    fi

    stage="$(mktemp -d "$dist_dir/.macwheels-build.XXXXXX")"
    cleanup() {
        if [[ -d "$stage/previous.app" && ! -e "$app_bundle" ]]; then
            if ! mv "$stage/previous.app" "$app_bundle"; then
                printf 'Previous app is in %s\n' "$stage/previous.app" >&2
                return
            fi
        fi
        rm -rf "$stage"
    }
    trap cleanup EXIT
    mkdir -p "$stage/MacWheels.app/Contents/MacOS" "$stage/MacWheels.app/Contents/Resources"
    printf '%s\n' "$build_hash" > "$stage/MacWheels.app/Contents/Resources/build.sha256"
    cp "$bin_dir/MacWheels" "$stage/MacWheels.app/Contents/MacOS/"
    cp packaging/Info.plist "$stage/MacWheels.app/Contents/"
    cp packaging/MacWheels.icns "$stage/MacWheels.app/Contents/Resources/"
    /usr/bin/codesign --force --sign - "$stage/MacWheels.app"
    /usr/bin/codesign --verify --strict "$stage/MacWheels.app"
    if [[ -d "$app_bundle" ]]; then
        mv "$app_bundle" "$stage/previous.app"
    fi
    mv "$stage/MacWheels.app" "$app_bundle"
fi

printf '%s\n' "$app_bundle"
if [[ "$mode" != --build-only ]]; then
    /usr/bin/open "$app_bundle"
fi
if [[ "$mode" == --verify ]]; then
    for attempt in {1..20}; do
        if [[ -n "$(running_pid)" ]]; then
            /usr/bin/file "$app_binary"
            /usr/bin/codesign --verify --strict --verbose=2 "$app_bundle"
            printf 'MacWheels is running.\n'
            exit 0
        fi
        sleep 0.25
    done
    printf 'MacWheels did not stay running after launch.\n' >&2
    exit 1
fi
