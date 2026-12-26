#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
trap 'echo "Bundle check failed at line $LINENO ($BASH_COMMAND)" >&2' ERR
contents="$1/Contents"
info="$contents/Info.plist"
exe="$contents/MacOS/Tideport"
sdk=$(xcrun --sdk macosx --show-sdk-version)
codesign --verify --deep --strict "$1"
test "$(plutil -extract LSMinimumSystemVersion raw "$info")" = 27.0
for key in CFBundleName CFBundleDisplayName CFBundleExecutable CFBundleIconName; do
    test "$(plutil -extract "$key" raw "$info")" = Tideport
done
test "$(plutil -extract CFBundleIdentifier raw "$info")" = io.github.barrosgusta.Tideport
test -s "$contents/Resources/Assets.car"
for page in index.html viewer.js viewer.css; do
    test -s "$contents/Resources/RemoteWeb/$page"
done
test -s "$contents/Resources/Tideport.icns"
test "$(ls -A "$contents/MacOS")" = Tideport
binaries=("$exe" "$contents/Frameworks/"*)
if otool -L "$exe" | grep -F 'ActivityKit.framework/' >/dev/null; then
    test "$(plutil -extract NSSupportsLiveActivities raw "$info")" = true
    test "$(plutil -extract CFBundleURLTypes.1.CFBundleURLSchemes.0 raw "$info")" = tideport-activity
    test "$(ls -A "$contents/PlugIns")" = TideportActivity.appex
    plugin="$contents/PlugIns/TideportActivity.appex"
    plist="$plugin/Contents/Info.plist"
    test "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$plist")" = com.apple.widgetkit-extension
    test "$(plutil -extract CFBundleIdentifier raw "$plist")" = io.github.barrosgusta.Tideport.Activity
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
echo "Verified Tideport for Apple silicon, macOS 27.0, SDK $sdk"
