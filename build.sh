#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
trap 'echo "Packaging failed at line $LINENO ($BASH_COMMAND)" >&2' ERR
cd "$(dirname "$0")"
mode=development
case ${1:-} in
    --release|--check-release|--check) mode=${1#--}; shift ;;
    -*) echo "Usage: $0 [--check | --check-release | --release] [output-directory]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo "Expected at most one output directory" >&2; exit 2; }
if [[ "$mode" == *release ]]; then
    out=${1:-build/releases}
    identity=release
    name=Tideport
else
    out=${1:-build/development}
    identity=development
    name="Tideport Dev"
fi
python3 Tools/registrations.py
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
app="$out/$name.app"
if [[ "$mode" == development && ( -e "$app" || -L "$app" ) ]]; then
    echo "Choose a fresh directory or archive the existing development app." >&2
    exit 1
fi
# Keep the release identity inside one disposable run. Never launch it on the build Mac.
work=$(mktemp -d "$out/.package.XXXXXX")
cleanup() {
    local status=$?
    # Even a direct process launch can register a temporary app. Only unregister our own test path.
    if [[ "$mode" == check && -d "$work/Tideport Dev.app" ]]; then
        local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
        if [[ -x "$lsregister" ]]; then "$lsregister" -u "$work/Tideport Dev.app" || status=1; fi
    fi
    rm -rf "$work"
    if [[ "$mode" != development ]]; then python3 Tools/registrations.py || status=1; fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
sdk=$(xcrun --sdk macosx --show-sdk-version)
target=$(plutil -extract LSMinimumSystemVersion raw Packaging/Info.plist)
args=(-c release -Xswiftc -warnings-as-errors -Xlinker -platform_version -Xlinker macos
    -Xlinker "$target" -Xlinker "$sdk")
swift build "${args[@]}"
bin=$(swift build "${args[@]}" --show-bin-path)
bundle="$work/$name.app"
contents="$bundle/Contents"
resources="$contents/Resources"
frameworks="$contents/Frameworks"
exe="$contents/MacOS/Tideport"
mkdir -p "$contents/MacOS" "$frameworks" "$resources"
cp "$bin/Tideport" "$exe"
cp Packaging/Info.plist "$contents/"
if [[ "$identity" == development ]]; then
    info="$contents/Info.plist"
    plutil -replace CFBundleIdentifier -string io.github.barrosgusta.Tideport.Dev "$info"
    for key in CFBundleName CFBundleDisplayName; do plutil -replace "$key" -string "Tideport Dev" "$info"; done
    # Only distributed builds may claim .torrent files or magnet links.
    plutil -remove CFBundleDocumentTypes "$info"
    plutil -remove UTImportedTypeDeclarations "$info"
    plutil -remove CFBundleURLTypes.0 "$info"
    plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes -json '["tideport-dev-activity"]' "$info"
fi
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
    host=$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")
    plutil -replace CFBundleIdentifier -string "$host.Activity" "$plugin/Contents/Info.plist"
    if [[ "$identity" == development ]]; then
        plutil -replace CFBundleDisplayName -string "Tideport Dev" "$plugin/Contents/Info.plist"
    fi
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
Tools/verify-build.sh "$bundle" "$identity"
case "$mode" in
    check)
        if Tools/verify-build.sh "$bundle" release > "$work/rejection.log" 2>&1; then
            echo "Development app passed release verification" >&2
            exit 1
        fi
        xcrun swift Tools/SmokeTest.swift "$bundle"
        xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library -D TIDEPORT_ADHOC \
            -target arm64-apple-macos27.0 Sources/Tideport/DownloadActivity.swift \
            Packaging/DownloadCard.swift Tools/RenderActivity.swift -o "$work/render"
        "$work/render"
        ;;
    release|check-release)
        if [[ "$mode" == check-release ]]; then
            Tools/package-dmg.sh "$bundle" "$work" --verify-only
        else
            Tools/package-dmg.sh "$bundle" "$out"
        fi
        ;;
    development)
        mv "$bundle" "$app"
        echo "Built $app"
        ;;
esac
