#!/bin/sh
# Builds EQ Bar (Release, signed with the personal team) and packages it as
# build/EQ-Bar-<version>.dmg: the app, an Applications shortcut to drag it onto, and the GPL
# licence with a pointer to the source. For your own Macs only: the app is signed with an
# Apple Development certificate and not notarized, so on another Mac it needs
# System Settings → Privacy & Security → Open Anyway the first time.
set -eu
cd "$(dirname "$0")/.."

app="build/DerivedData/Build/Products/Release/EQ Bar.app"
staging="build/dmg"

# On a fresh clone the Swift bindings don't exist yet, and Xcode lists its sources before the
# Run Script phase can generate them. Generate them first.
./scripts/build-core.sh

echo "Building EQ Bar (Release)…"
xcodebuild -project "app/EQ Bar.xcodeproj" -scheme "EQ Bar" -configuration Release \
    -derivedDataPath build/DerivedData -quiet build
codesign --verify --strict "$app"

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app/Contents/Info.plist")
dmg="build/EQ-Bar-$version-$build.dmg"

rm -rf "$staging"
mkdir -p "$staging"
ditto "$app" "$staging/EQ Bar.app"
ln -s /Applications "$staging/Applications"
cp LICENSE "$staging/LICENSE.txt"
cat > "$staging/Source.txt" <<EOF
EQ Bar $version ($build) is free software under the GNU GPL version 3 (LICENSE.txt).
Its source code: https://github.com/bwarren85/eqbar
Based on https://github.com/dylenq/macos-parametric-eq

Needs macOS 27.3 or later on Apple silicon.
To install, drag EQ Bar onto Applications.
EOF

rm -f "$dmg"
hdiutil create -volname "EQ Bar" -srcfolder "$staging" -fs APFS -format UDZO -quiet "$dmg"
hdiutil verify -quiet "$dmg"
rm -rf "$staging"
echo "Made $dmg ($(du -h "$dmg" | cut -f1 | tr -d ' '))"
