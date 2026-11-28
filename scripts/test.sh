#!/bin/sh
# The quality gate (design decision 18). Every step must exit 0.
set -eu
cd "$(dirname "$0")/.."

step() { printf '\n== %s\n' "$*"; }

step "swift format lint"
swift format lint --strict --recursive App KabanCore/Sources KabanCore/Tests KabanCore/Package.swift

step "swift build (warnings as errors)"
swift build --package-path KabanCore -Xswiftc -warnings-as-errors

step "swift test"
swift test --package-path KabanCore

step "xcodebuild Release build (warnings as errors)"
xcodebuild -project KabanMac.xcodeproj -scheme KabanMac -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath build/DerivedData SWIFT_TREAT_WARNINGS_AS_ERRORS=YES -quiet build

step "bundle checks"
app="build/DerivedData/Build/Products/Release/Kaban.app"
plist="$app/Contents/Info.plist"
fail() { echo "FAIL: $*" >&2; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = "xyz.databeets.kaban" ] ||
    fail "bundle identifier"
# App Transport Security: exactly the two loopback exception domains, nothing wider (design decision 13).
if /usr/libexec/PlistBuddy -c 'Print :NSAppTransportSecurity:NSAllowsLocalNetworking' "$plist" >/dev/null 2>&1; then
    fail "NSAllowsLocalNetworking is set"
fi
for key in NSAllowsArbitraryLoads NSAllowsArbitraryLoadsInWebContent NSAllowsArbitraryLoadsForMedia; do
    if /usr/libexec/PlistBuddy -c "Print :NSAppTransportSecurity:$key" "$plist" >/dev/null 2>&1; then
        fail "$key is set"
    fi
done
ats_keys="$(/usr/libexec/PlistBuddy -c 'Print :NSAppTransportSecurity' "$plist" | sed -n 's/^    \([^ ]*\) = .*/\1/p' | sort | tr '\n' ' ')"
[ "$ats_keys" = "NSExceptionDomains " ] || fail "App Transport Security keys are '$ats_keys'"
domains="$(/usr/libexec/PlistBuddy -c 'Print :NSAppTransportSecurity:NSExceptionDomains' "$plist" | sed -n 's/^    \([^ ]*\) = Dict.*/\1/p' | sort | tr '\n' ' ')"
[ "$domains" = "127.0.0.1 localhost " ] || fail "exception domains are '$domains'"
for host in 127.0.0.1 localhost; do
    value="$(/usr/libexec/PlistBuddy -c "Print :NSAppTransportSecurity:NSExceptionDomains:$host:NSExceptionAllowsInsecureHTTPLoads" "$plist")" ||
        fail "ATS exception for $host"
    [ "$value" = "true" ] || fail "ATS exception for $host"
done
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
codesign -d --entitlements - --xml "$app" >"$tmp/ent.plist" 2>/dev/null
keys="$(/usr/libexec/PlistBuddy -c 'Print' "$tmp/ent.plist" | sed -n 's/^ *\([^ ]*\) = \(.*\)$/\1=\2/p' | sort | tr '\n' ' ')"
expected="com.apple.security.app-sandbox=true com.apple.security.network.client=true "
[ "$keys" = "$expected" ] || fail "entitlements are '$keys', expected '$expected'"
codesign --verify --strict "$app" || fail "signature does not verify"
echo "bundle checks passed"

printf '\nQuality gate passed.\n'
