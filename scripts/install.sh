#!/bin/sh
# Builds EQ Bar (Release, signed with the personal team) and installs it as
# /Applications/EQ Bar.app, then opens it. A running EQ Bar is asked to quit first, which
# restores normal audio before the copy. Nothing else is installed: no launch agents or
# helpers. Open at Login is a switch in the app's panel.
set -eu
cd "$(dirname "$0")/.."

app="build/DerivedData/Build/Products/Release/EQ Bar.app"
dest="/Applications/EQ Bar.app"
staging="/Applications/.EQ Bar.app.installing"

# On a fresh clone the Swift bindings don't exist yet, and Xcode lists its sources before the
# Run Script phase can generate them. Generate them first.
./scripts/build-core.sh

echo "Building EQ Bar (Release)…"
xcodebuild -project "app/EQ Bar.xcodeproj" -scheme "EQ Bar" -configuration Release \
    -derivedDataPath build/DerivedData -quiet build
codesign --verify --strict "$app"

if pgrep -x "EQ Bar" >/dev/null; then
    echo "Quitting the running EQ Bar…"
    osascript -e 'tell application id "local.brad.eqbar" to quit' || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -x "EQ Bar" >/dev/null || break
        sleep 1
    done
    if pgrep -x "EQ Bar" >/dev/null; then
        echo "EQ Bar is still running. Quit it from its panel and run this again." >&2
        exit 1
    fi
fi

# Copy next to the destination first, so a failed copy never leaves a half-installed app.
rm -rf "$staging"
ditto "$app" "$staging"
rm -rf "$dest"
mv "$staging" "$dest"
echo "Installed $dest"
open "$dest"
