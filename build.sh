#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
trap 'echo "Packaging failed at line $LINENO ($BASH_COMMAND)" >&2' ERR
cd "$(dirname "$0")"
out=${1:-build/macos}
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
app="$out/Tideport.app"
if [[ -e "$app" || -L "$app" ]]; then
    echo "Choose a fresh output directory to keep the previous build intact." >&2
    exit 1
fi
work=$(mktemp -d "$out/.package.XXXXXX")
trap 'rm -rf "$work"' EXIT
sdk=$(xcrun --sdk macosx --show-sdk-version)
target=$(plutil -extract LSMinimumSystemVersion raw Packaging/Info.plist)
args=(-c release -Xswiftc -warnings-as-errors -Xlinker -platform_version -Xlinker macos
    -Xlinker "$target" -Xlinker "$sdk")
swift build "${args[@]}"
bin=$(swift build "${args[@]}" --show-bin-path)
bundle="$work/Tideport.app"
contents="$bundle/Contents"
resources="$contents/Resources"
frameworks="$contents/Frameworks"
exe="$contents/MacOS/Tideport"
mkdir -p "$contents/MacOS" "$frameworks" "$resources"
cp "$bin/Tideport" "$exe"
cp Packaging/Info.plist "$contents/"
cp -R Sources/Tideport/RemoteWeb "$resources/"
cp COPYING COPYING.GPLv2 COPYING.GPLv3 AUTHORS Packaging/*-LICENSE.txt "$resources/"
xcrun actool --output-format human-readable-text --notices --warnings --platform macosx \
    --minimum-deployment-target "$target" --target-device mac --app-icon Tideport \
    --output-partial-info-plist "$work/icon.plist" --compile "$resources" "$PWD/Packaging/Tideport.icon"
/usr/libexec/PlistBuddy -c "Merge '$work/icon.plist'" "$contents/Info.plist"
plutil -lint "$contents/Info.plist"

# A Homebrew installation can rewrite the bottle's @rpath install name
# to an absolute path. Resolve either spelling and embed the same ABI.
ltref=$(otool -L "$exe" | awk '/\/libtorrent-rasterbar\.[0-9.]+\.dylib /{sub(/^\t/,"");sub(/ \(compatibility.*/,"");print}')
ltname=$(basename "$ltref")
ltroot=$(otool -l "$exe" | awk '/cmd LC_RPATH/{getline;getline;sub(/^ *path /,"");sub(/ \(offset .*/,""); if (/\/libtorrent-rasterbar(\/[0-9._]+)?\/lib$/)print}')
case "$ltref" in
    @rpath/*) sourceLibrary="$ltroot/$ltname" ;;
    /*) sourceLibrary="$ltref" ;;
    *) otool -L "$exe"; echo "Missing libtorrent dependency" >&2; exit 1 ;;
esac
echo "Embedding $ltref from $sourceLibrary"
if [[ ! -f "$sourceLibrary" ]]; then
    otool -l "$exe" | grep -A2 LC_RPATH >&2
    exit 1
fi
cp -L "$sourceLibrary" "$frameworks/$ltname"
if [[ "$ltref" != "@rpath/$ltname" ]]; then
    install_name_tool -change "$ltref" "@rpath/$ltname" "$exe"
fi
if [[ -n "$ltroot" ]]; then install_name_tool -delete_rpath "$ltroot" "$exe"; fi
xcrun strip -S -x "$exe"
while IFS= read -r path; do
    cp -L "$path" "$frameworks/$(basename "$path")"
done < <(otool -L "$frameworks/$ltname" | awk '/^\t\/.*\/lib(ssl|crypto)\..*dylib /{print $1}')
sign=(codesign --force --sign "${SIGN_IDENTITY:--}")
if [[ -n "${SIGN_IDENTITY:-}" ]]; then sign+=(--options runtime --timestamp); fi
for library in "$frameworks/"*.dylib; do
    chmod u+w "$library"
    # Homebrew can also add Cellar search paths inside a poured dylib.
    # All non-system dependencies below resolve through the app's Frameworks rpath.
    while IFS= read -r search; do
        install_name_tool -delete_rpath "$search" "$library"
    done < <(otool -l "$library" | awk '/cmd LC_RPATH/ {
        getline; getline; sub(/^ *path /,""); sub(/ \(offset .*/,"");
        if (/^\/(opt\/homebrew|usr\/local|Volumes|Users)\//) print
    }' | sort -u)
    install_name_tool -id "@rpath/$(basename "$library")" "$library"
    while IFS= read -r dependency; do
        test -s "$frameworks/$(basename "$dependency")"
        install_name_tool -change "$dependency" "@rpath/$(basename "$dependency")" "$library"
    done < <(otool -L "$library" | awk '/^\t\/.*\/lib(ssl|crypto)\..*dylib /{print $1}')
    "${sign[@]}" "$library"
done
# Earlier SDKs can still build the persistent menu. Release builds use 27.3+.
if otool -L "$exe" | grep -F 'ActivityKit.framework/' >/dev/null; then
    plugin="$contents/PlugIns/TideportActivity.appex"
    mkdir -p "$plugin/Contents/MacOS"
    plutil -insert NSSupportsLiveActivities -bool true "$contents/Info.plist"
    cp Packaging/Activity.plist "$plugin/Contents/Info.plist"
    for key in CFBundleVersion CFBundleShortVersionString; do
        value=$(plutil -extract "$key" raw "$contents/Info.plist")
        plutil -insert "$key" -string "$value" "$plugin/Contents/Info.plist"
    done
    # WidgetKit extensions on macOS require the extension entry point.
    widget_flags=(-O -target arm64-apple-macos27.3)
    if [[ "${SIGN_IDENTITY:--}" == "-" ]]; then widget_flags+=(-D TIDEPORT_ADHOC); fi
    xcrun swiftc "${widget_flags[@]}" -swift-version 6 -warnings-as-errors \
        -parse-as-library -application-extension -Xlinker -e -Xlinker _NSExtensionMain \
        -module-name TideportActivity Sources/Tideport/DownloadActivity.swift \
        Packaging/DownloadCard.swift Packaging/LiveActivity.swift \
        -o "$plugin/Contents/MacOS/TideportActivity"
    bash Tools/extract-intents.sh "$bundle"
    "${sign[@]}" --entitlements Packaging/Activity.entitlements "$plugin"
fi
"${sign[@]}" "$bundle"
Tools/verify-build.sh "$bundle"
mv "$bundle" "$app"
echo "Built $app"
