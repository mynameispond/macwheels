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

script_path="$(/bin/realpath "${BASH_SOURCE[0]}")"
cd -P "$(dirname "$script_path")/.."

running_pid() {
    [[ -f "$app_binary" ]] || return 0
    # A mapped file is only a candidate. Check the process executable before using its PID.
    { /usr/sbin/lsof -w -t -a -d txt -- "$app_binary" || [[ $? == 1 ]]; } |
        "$stage/publish_app" running "$app_binary"
}

check_destination() {
    if [[ -L "$app_bundle" || ( -e "$app_bundle" && ! -f "$app_binary" ) ]]; then
        printf 'Choose a different location for the existing item at %s before building.\n' "$app_bundle" >&2
        exit 1
    fi
}

check_not_running() {
    local pids
    pids="$(running_pid)"
    if [[ -n "$pids" ]]; then
        printf 'Quit the running MacWheels app before rebuilding it.\n' >&2
        exit 1
    fi
}

mkdir -p dist
dist_dir="$(/bin/realpath dist)"
app_bundle="$dist_dir/MacWheels.app"
app_binary="$app_bundle/Contents/MacOS/MacWheels"

# Keep the descriptor open through packaging and launch so concurrent builds share one lock.
exec 9<>"$dist_dir/.macwheels-build.lock"
if [[ ! -x /usr/bin/lockf ]] || ! /usr/bin/lockf -s 9 2>/dev/null; then
    # Older macOS releases lack descriptor mode in lockf.
    /usr/bin/perl -MFcntl=LOCK_EX -e '
        open(my $lock, "<&=9") or die "Could not open the build lock: $!\n";
        flock($lock, LOCK_EX) or die "Could not lock the build directory: $!\n";
    '
fi

swift build --configuration release --arch arm64 --product MacWheels
bin_dir="$(swift build --configuration release --arch arm64 --show-bin-path)"
/usr/bin/plutil -lint packaging/Info.plist

check_destination

build_hash="$(/usr/bin/shasum -a 256 "$bin_dir/MacWheels" | /usr/bin/cut -d ' ' -f 1)"
receipt="$app_bundle/Contents/Resources/build.sha256"
if [[ "$mode" == --verify ]]; then
    stage="$(mktemp -d "$dist_dir/.macwheels-build.XXXXXX")"
    trap 'rm -rf "$stage"' EXIT
    /usr/bin/xcrun clang -Wall -Wextra -Werror script/publish_app.c -o "$stage/publish_app"
fi
if [[ ! -f "$receipt" || "$(cat "$receipt")" != "$build_hash" ]] || \
   ! cmp -s packaging/MacWheels.icns "$app_bundle/Contents/Resources/MacWheels.icns" || \
   ! cmp -s packaging/Info.plist "$app_bundle/Contents/Info.plist" || \
   ! /usr/bin/codesign --verify --strict "$app_bundle" 2>/dev/null; then
    if [[ "$mode" != --verify ]]; then
        stage="$(mktemp -d "$dist_dir/.macwheels-build.XXXXXX")"
        trap 'rm -rf "$stage"' EXIT
        /usr/bin/xcrun clang -Wall -Wextra -Werror script/publish_app.c -o "$stage/publish_app"
    fi
    check_not_running
    mkdir -p "$stage/MacWheels.app/Contents/MacOS" "$stage/MacWheels.app/Contents/Resources"
    printf '%s\n' "$build_hash" > "$stage/MacWheels.app/Contents/Resources/build.sha256"
    cp "$bin_dir/MacWheels" "$stage/MacWheels.app/Contents/MacOS/"
    cp packaging/Info.plist "$stage/MacWheels.app/Contents/"
    cp packaging/MacWheels.icns "$stage/MacWheels.app/Contents/Resources/"
    /usr/bin/codesign --force --sign - "$stage/MacWheels.app"
    /usr/bin/codesign --verify --strict "$stage/MacWheels.app"
    check_destination
    check_not_running
    publish_mode=install
    if [[ -d "$app_bundle" ]]; then
        publish_mode=replace
    fi
    # The old app stays reachable until the staged, signed app takes its place.
    "$stage/publish_app" "$publish_mode" "$stage/MacWheels.app" "$app_bundle"
fi

printf '%s\n' "$app_bundle"
if [[ "$mode" != --build-only ]]; then
    /usr/bin/open "$app_bundle" 9>&-
fi
if [[ "$mode" == --verify ]]; then
    for attempt in {1..20}; do
        pids="$(running_pid)"
        while IFS= read -r pid; do
            if [[ -n "$pid" ]] && "$app_binary" --check-launch "$pid"; then
                /usr/bin/file "$app_binary"
                /usr/bin/codesign --verify --strict --verbose=2 "$app_bundle"
                printf 'MacWheels is running.\n'
                exit 0
            fi
        done <<<"$pids"
        sleep 0.25
    done
    printf 'MacWheels did not finish launching.\n' >&2
    exit 1
fi
