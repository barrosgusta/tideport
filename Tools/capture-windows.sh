#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
work=$(mktemp -d "$PWD/build/capture.XXXXXXXX")
# The sample app needs no access to the checkout or removable disks to pass window IDs.
out=$(mktemp -d "${TMPDIR:-/tmp}/tideport-screens.XXXXXXXX")
trap 'rm -rf "$work" "$out"' EXIT
cp -R Sources Tests Package.swift "$work/"
if [[ -d .deps ]]; then ln -s "$PWD/.deps" "$work/.deps"; fi
cp Tools/DocumentationApp.swift "$work/Sources/Tideport/TideportApp.swift"
cp Tests/TideportTests/SampleLibrary.swift Packaging/DownloadCard.swift "$work/Sources/Tideport/"
args=(--package-path "$work" -Xswiftc -DDOCUMENTATION_APP -Xswiftc -warnings-as-errors)
swift build "${args[@]}" --product Tideport
app="$work/Tideport Samples.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -R Sources/Tideport/RemoteWeb "$app/Contents/Resources/"
cp "$(swift build "${args[@]}" --show-bin-path)/Tideport" "$app/Contents/MacOS/"
plutil -create xml1 "$app/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string io.github.barrosgusta.Tideport.Samples "$app/Contents/Info.plist"
plutil -insert CFBundleExecutable -string Tideport "$app/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist"
# A local bottle can point outside the sample bundle. Reuse the matching
# packaged libraries when capturing from a removable development volume.
if [[ -n "${TIDEPORT_SAMPLE_APP:-}" && -d .deps/libtorrent-rasterbar ]]; then
    ditto "$TIDEPORT_SAMPLE_APP/Contents/Frameworks" "$app/Contents/Frameworks"
    install_name_tool -delete_rpath "$work/.deps/libtorrent-rasterbar/lib" "$app/Contents/MacOS/Tideport"
fi
codesign --force --sign - "$app"
open -n -W "$app" --args "$out" -ApplePersistenceIgnoreState YES -AppleLanguages '(en)' -AppleLocale en_US &
launcher=$!
sleep 1
osascript -e 'tell application id "io.github.barrosgusta.Tideport.Samples" to activate'
while kill -0 "$launcher" 2>/dev/null; do
    for request in "$out"/*.png.window; do
        if [[ -f "$request" ]]; then
            window_id=$(cat "$request")
            [[ "$window_id" =~ ^[1-9][0-9]*$ ]]
            /usr/sbin/screencapture -x -t png -l "$window_id" "${request%.window}"
            rm "$request"
        fi
    done
    sleep 0.1
done
wait "$launcher"
if [[ -e "$out/error.txt" ]]; then cat "$out/error.txt" >&2; exit 1; fi
for image in "$out"/{transfers,transfers-narrow,automation,menu-bar,live-activity,connection,remote-viewer}-{light,dark}.png; do
    test -s "$image"
done
review=$(mktemp -d "$PWD/build/screenshots.XXXXXXXX")
mv "$out"/*.png "$review/"
echo "Review captures in $review"
