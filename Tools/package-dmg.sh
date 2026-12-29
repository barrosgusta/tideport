#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
app=$1
"$root/Tools/verify-build.sh" "$app"
if [[ ! -d "$app/Contents/PlugIns/TideportActivity.appex" ]]; then
    if [[ "${3:-}" != --verify-only ]]; then
        echo "Release packaging needs the Live Activity extension. Use Xcode 27.3 or newer." >&2
        exit 1
    fi
    echo "Testing the earlier SDK fallback without an extension. No distributable will be retained."
fi
command -v dmgbuild >/dev/null || { echo "Install dmgbuild as described in RELEASING.md." >&2; exit 1; }
mkdir -p "$2"
out=$(cd "$2" && pwd -P)
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
if [[ -n "${BETA_NUMBER:-}" ]]; then
    [[ "$BETA_NUMBER" =~ ^[1-9][0-9]*$ ]] || { echo "Expected a positive beta number." >&2; exit 1; }
    version="$version-beta.$BETA_NUMBER"
fi
name="Tideport-$version-macOS-arm64.dmg"
for file in "$out/$name" "$out/$name.sha256"; do
    if [[ -e "$file" || -L "$file" ]]; then
        echo "Refusing to overwrite $file." >&2
        exit 1
    fi
done
work=$(mktemp -d "$out/.dmg.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export TMPDIR="$work/tmp/"
mkdir "$TMPDIR"
ditto --noextattr --norsrc "$app" "$work/Tideport.app"
xcrun swift "$root/Packaging/DiskBackground.swift" "$work"
TIDEPORT_DMG_STAGE="$work" dmgbuild -s "$root/Packaging/dmg.py" "Tideport" "$work/$name"
sign=(codesign -s "${SIGN_IDENTITY:--}" -i io.github.barrosgusta.Tideport.dmg)
if [[ -n "${SIGN_IDENTITY:-}" ]]; then sign+=(--timestamp); fi
"${sign[@]}" "$work/$name"
"$root/Tools/verify-dmg.sh" "$work/$name" "$app"
(cd "$work" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
if [[ "${3:-}" == --verify-only ]]; then
    echo "Verified temporary installer $name"
    exit 0
fi
mv "$work/$name" "$work/$name.sha256" "$out/"
echo "Verified $out/$name"
