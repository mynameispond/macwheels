#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

developer_dir="$(xcode-select -p)"
macro="$developer_dir/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$macro" && ! -d "$developer_dir/Platforms" ]]; then
    exec swift test --disable-xctest -Xswiftc -load-plugin-library -Xswiftc "$macro" "$@"
fi

exec swift test --disable-xctest "$@"
