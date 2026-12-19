#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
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
cp COPYING COPYING.GPLv2 COPYING.GPLv3 AUTHORS Packaging/*-LICENSE.txt "$resources/"
xcrun actool --output-format human-readable-text --notices --warnings --platform macosx \
    --minimum-deployment-target "$target" --target-device mac --app-icon Tideport \
    --output-partial-info-plist "$work/icon.plist" --compile "$resources" "$PWD/Packaging/Tideport.icon"
/usr/libexec/PlistBuddy -c "Merge '$work/icon.plist'" "$contents/Info.plist"
plutil -lint "$contents/Info.plist"

# The package's development rpath is unnecessary once the dylibs are embedded.
ltroot=$(otool -l "$exe" | awk '/cmd LC_RPATH/{getline;getline;sub(/^ *path /,"");sub(/ \(offset .*/,""); if (/libtorrent-rasterbar\/lib$/)print}')
ltname=$(otool -L "$exe" | awk '/@rpath\/libtorrent-rasterbar/{sub("@rpath/","",$1); print $1}')
test -f "$ltroot/$ltname"
cp -L "$ltroot/$ltname" "$frameworks/$ltname"
install_name_tool -delete_rpath "$ltroot" "$exe"
xcrun strip -S -x "$exe"
while IFS= read -r path; do
    cp -L "$path" "$frameworks/$(basename "$path")"
done < <(otool -L "$frameworks/$ltname" | awk '/^\t\/.*\/lib(ssl|crypto)\..*dylib /{print $1}')
sign=(codesign --force --sign "${SIGN_IDENTITY:--}")
if [[ -n "${SIGN_IDENTITY:-}" ]]; then sign+=(--options runtime --timestamp); fi
for library in "$frameworks/"*.dylib; do
    chmod u+w "$library"
    install_name_tool -id "@rpath/$(basename "$library")" "$library"
    while IFS= read -r dependency; do
        test -s "$frameworks/$(basename "$dependency")"
        install_name_tool -change "$dependency" "@rpath/$(basename "$dependency")" "$library"
    done < <(otool -L "$library" | awk '/^\t\/.*\/lib(ssl|crypto)\..*dylib /{print $1}')
    "${sign[@]}" "$library"
done
"${sign[@]}" "$bundle"
Tools/verify-build.sh "$bundle"
mv "$bundle" "$app"
echo "Built $app"
