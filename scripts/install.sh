#!/bin/sh
# Copies the Release build to ~/Applications/Kaban.app, replacing an earlier copy.
# Run scripts/build.sh first. Quit Kaban before installing.
set -eu
cd "$(dirname "$0")/.."
product="build/DerivedData/Build/Products/Release/Kaban.app"
target="$HOME/Applications/Kaban.app"
if [ ! -d "$product" ]; then
    echo "No build at $product; run scripts/build.sh first." >&2
    exit 1
fi
if pgrep -x Kaban >/dev/null 2>&1; then
    echo "Kaban is running; quit it first." >&2
    exit 1
fi
mkdir -p "$HOME/Applications"
rm -rf "$target"
ditto "$product" "$target"
# Make Launch Services, and so the Dock, Notification Centre and UI tests, prefer the installed copy.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$lsregister" -u "$product" >/dev/null 2>&1 || true
"$lsregister" -f "$target" >/dev/null 2>&1 || true
echo "Installed $target"
