#!/bin/bash
# Build public packages in a fresh directory. Never inherit a local monitor map.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(cat VERSION)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid VERSION" >&2; exit 1; }
release_dir="${SCREENPILOT_RELEASE_DIR:-$PWD/dist/release-$version}"
app_dir="$release_dir/屏幕管家.app"
mapping="Config/VerifiedInputs.example.json"
if [[ "${SCREENPILOT_VERIFIED_INPUTS:-$mapping}" != "$mapping" ]]; then
    echo "Use build-app.sh for a private build. Releases require the empty example mapping." >&2
    exit 1
fi
python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1])) == [] else "Public mapping must be empty")' "$mapping"
mkdir -p "$(dirname "$release_dir")"
# Refuse to mix builds with earlier artifacts or a customized .app.
mkdir "$release_dir"
python3 scripts/package-windows-ready.py
python3 -m unittest discover -s Tests -p 'test_*.py'
SCREENPILOT_APP_DIR="$app_dir" SCREENPILOT_VERIFIED_INPUTS="$mapping" ./scripts/build-app.sh
cmp "$mapping" "$app_dir/Contents/Resources/VerifiedInputs.json"
python3 scripts/package_support.py --check-app "$app_dir"
test "$(plutil -extract CFBundleShortVersionString raw "$app_dir/Contents/Info.plist")" = "$version"
test "$(lipo -archs "$app_dir/Contents/MacOS/ScreenPilot")" = arm64
cp dist/ScreenPilot-Windows.zip "$release_dir/ScreenPilot-$version-Windows.zip"
cp dist/ScreenPilot-WindowsBridge.zip "$release_dir/ScreenPilot-$version-WindowsBridge-source.zip"
ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$release_dir/ScreenPilot-$version-macOS-arm64.zip"
staging_dir="$release_dir/dmg-content"
mkdir "$staging_dir"
ditto "$app_dir" "$staging_dir/屏幕管家.app"
ln -s /Applications "$staging_dir/Applications"
cp "$app_dir/Contents/Resources/README.md" "$staging_dir/README.md"
cp LICENSE "$staging_dir/LICENSE.txt"
dmg="$release_dir/ScreenPilot-$version-macOS-arm64.dmg"
if diskutil image create from --help 2>&1 | grep -q -- '--volumeName'; then
    diskutil image create from --format UDZO --volumeName "ScreenPilot $version" "$staging_dir" "$dmg"
else
    hdiutil create -volname "ScreenPilot $version" -srcfolder "$staging_dir" -format UDZO "$dmg"
fi
(cd "$release_dir" && shasum -a 256 ScreenPilot-*.zip ScreenPilot-*.dmg > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
printf 'Release files: %s\n' "$release_dir"
