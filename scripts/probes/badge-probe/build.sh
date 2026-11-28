#!/bin/sh
# Builds the badge probes as ~/Applications/Badge Probe 1.app, 2.app and 3.app (case 4 is case 3's app launched
# with --custom-icon). Signed ad hoc and sandboxed, like Kaban. `build.sh --remove` deletes them.
set -eu
cd "$(dirname "$0")"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for n in 1 2 3; do
    target="$HOME/Applications/Badge Probe $n.app"
    if [ "${1:-}" = "--remove" ]; then
        "$lsregister" -u "$target" >/dev/null 2>&1 || true
        rm -rf "$target"
        echo "Removed $target"
        continue
    fi
    work="$(mktemp -d)"
    app="$work/Badge Probe $n.app"
    mkdir -p "$app/Contents/MacOS"
    sed -e "s/@N@/$n/g" Info.plist.in >"$app/Contents/Info.plist"
    swiftc -O -target arm64-apple-macos26.0 -o "$app/Contents/MacOS/BadgeProbe" main.swift
    codesign --force --sign - --options runtime --entitlements ../login-item-probe/probe.entitlements "$app" 2>/dev/null
    mkdir -p "$HOME/Applications"
    rm -rf "$target"
    ditto "$app" "$target"
    rm -rf "$work"
    "$lsregister" -f "$target" >/dev/null 2>&1 || true
    echo "Installed $target"
done
