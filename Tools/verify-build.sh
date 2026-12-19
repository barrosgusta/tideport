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
test -s "$contents/Resources/Tideport.icns"
test "$(ls -A "$contents/MacOS")" = Tideport
test ! -d "$contents/PlugIns"
metadata=$(xcrun vtool -arch arm64 -show-build "$exe")
test "$(awk '$1=="minos" {print $2}' <<<"$metadata")" = 27.0
test "$(awk '$1=="sdk" {print $2}' <<<"$metadata")" = "$sdk"
otool -L "$exe" | grep -E '@rpath/libtorrent-rasterbar\.2\.1(\.[0-9]+)?\.dylib'
for binary in "$exe" "$contents/Frameworks/"*; do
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
