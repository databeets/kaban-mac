#!/bin/sh
# Builds the login-item probe of task 8.1 and installs it as ~/Applications/KabanLoginProbe.app, signed ad hoc with
# the same sandbox entitlements and hardened runtime as Kaban. `build.sh --remove` unregisters nothing (run the
# app with --unregister first) and deletes the installed copy.
set -eu
cd "$(dirname "$0")"
target="$HOME/Applications/KabanLoginProbe.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [ "${1:-}" = "--remove" ]; then
    "$lsregister" -u "$target" >/dev/null 2>&1 || true
    rm -rf "$target"
    echo "Removed $target"
    exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/KabanLoginProbe.app/Contents/MacOS"
cp Info.plist "$work/KabanLoginProbe.app/Contents/Info.plist"
swiftc -O -target arm64-apple-macos26.0 -o "$work/KabanLoginProbe.app/Contents/MacOS/KabanLoginProbe" main.swift
codesign --force --sign - --options runtime --entitlements probe.entitlements "$work/KabanLoginProbe.app"
mkdir -p "$HOME/Applications"
rm -rf "$target"
ditto "$work/KabanLoginProbe.app" "$target"
"$lsregister" -f "$target" >/dev/null 2>&1 || true
codesign -dv "$target" 2>&1 | grep -E "Identifier|Signature|flags"
echo "Installed $target"
