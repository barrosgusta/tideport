#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
trap 'echo "Bundle check failed at line $LINENO ($BASH_COMMAND)" >&2' ERR
case ${2:-release} in
    release) id=io.github.barrosgusta.Tideport; name=Tideport; scheme=tideport-activity ;;
    development) id=io.github.barrosgusta.Tideport.Dev; name="Tideport Dev"; scheme=tideport-dev-activity ;;
    *) echo "Unknown build identity" >&2; exit 2 ;;
esac
contents="$1/Contents"
info="$contents/Info.plist"
exe="$contents/MacOS/Tideport"
sdk=$(xcrun --sdk macosx --show-sdk-version)
codesign --verify --deep --strict "$1"
test "$(plutil -extract LSMinimumSystemVersion raw "$info")" = 27.0
for key in CFBundleName CFBundleDisplayName; do
    test "$(plutil -extract "$key" raw "$info")" = "$name"
done
for key in CFBundleExecutable CFBundleIconName; do
    test "$(plutil -extract "$key" raw "$info")" = Tideport
done
test "$(plutil -extract CFBundleIdentifier raw "$info")" = "$id"
python3 - "$info" "$scheme" <<'PYTHON'
import plistlib, sys
with open(sys.argv[1], "rb") as stream:
    info = plistlib.load(stream)
schemes = [scheme for entry in info["CFBundleURLTypes"] for scheme in entry["CFBundleURLSchemes"]]
expected = [sys.argv[2]]
if sys.argv[2] == "tideport-activity":
    expected.insert(0, "magnet")
    if info["CFBundleDocumentTypes"][0]["LSItemContentTypes"] != ["org.bittorrent.torrent"]:
        raise SystemExit("Missing release torrent handler")
elif "CFBundleDocumentTypes" in info or "UTImportedTypeDeclarations" in info:
    raise SystemExit("Development builds must not register torrent files")
if schemes != expected:
    raise SystemExit("Unexpected URL handlers")
PYTHON
test -s "$contents/Resources/Assets.car"
for page in index.html viewer.js viewer.css; do
    test -s "$contents/Resources/RemoteWeb/$page"
done
test -s "$contents/Resources/Tideport.icns"
test "$(ls -A "$contents/MacOS")" = Tideport
binaries=("$exe" "$contents/Frameworks/"*)
if otool -L "$exe" | grep -F 'ActivityKit.framework/' >/dev/null; then
    test "$(plutil -extract NSSupportsLiveActivities raw "$info")" = true
    test "$(ls -A "$contents/PlugIns")" = TideportActivity.appex
    plugin="$contents/PlugIns/TideportActivity.appex"
    plist="$plugin/Contents/Info.plist"
    test "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$plist")" = com.apple.widgetkit-extension
    test "$(plutil -extract CFBundleIdentifier raw "$plist")" = "$id.Activity"
    test "$(plutil -extract CFBundleDisplayName raw "$plist")" = "$name"
    for key in CFBundleVersion CFBundleShortVersionString; do
        test "$(plutil -extract "$key" raw "$plist")" = "$(plutil -extract "$key" raw "$info")"
    done
    for bundle in "$contents" "$plugin/Contents"; do
        metadata="$bundle/Resources/Metadata.appintents/extract.actionsdata"
        test -s "$metadata"
        test "$(plutil -extract actions.ControlDownloadIntent.parameters.0.name raw "$metadata")" = token
        test "$(plutil -extract actions.ControlDownloadIntent.isDiscoverable raw "$metadata")" = false
    done
    codesign --verify --strict "$plugin"
    sandbox=$(codesign -d --entitlements - --xml "$plugin" 2>/dev/null |
        plutil -extract 'com\.apple\.security\.app-sandbox' raw -o - -)
    test "$sandbox" = true
    widget="$plugin/Contents/MacOS/TideportActivity"
    test "$(xcrun vtool -arch arm64 -show-build "$widget" | awk '$1=="minos" {print $2}')" = 27.3
    otool -l "$exe" | awk '$1=="cmd" {cmd=$2} /ActivityKit.framework/ && cmd=="LC_LOAD_WEAK_DYLIB" {found=1} END {exit !found}'
    binaries+=("$widget")
else
    test ! -d "$contents/PlugIns"
fi
metadata=$(xcrun vtool -arch arm64 -show-build "$exe")
test "$(awk '$1=="minos" {print $2}' <<<"$metadata")" = 27.0
test "$(awk '$1=="sdk" {print $2}' <<<"$metadata")" = "$sdk"
otool -L "$exe" | grep -E '@rpath/libtorrent-rasterbar\.2\.1(\.[0-9]+)?\.dylib'
for binary in "${binaries[@]}"; do
    test "$(lipo -archs "$binary")" = arm64
    if otool -l "$binary" | grep -E ' (name|path) .*(Qt[A-Z]|libQt|/opt/homebrew/|/usr/local/|/Volumes/|/Users/)'; then
        echo "Unexpected runtime dependency in $binary" >&2
        exit 1
    fi
    while IFS= read -r dep; do
        case "$dep" in
            /usr/lib/*|/System/Library/*) ;;
            @rpath/libtorrent-rasterbar.*|@rpath/libcrypto.*|@rpath/libssl.*)
                test -s "$contents/Frameworks/${dep#@rpath/}" ;;
            *) echo "Unexpected dependency $dep" >&2; exit 1 ;;
        esac
    done < <(otool -L "$binary" | tail -n +2 | awk '{print $1}')
done
echo "Verified $name for Apple silicon, macOS 27.0, SDK $sdk"
