#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
tools=$(cd "$(dirname "$0")" && pwd -P)
image=$1
app=$2
codesign --verify --strict "$image"
hdiutil verify "$image" -quiet
work=$(mktemp -d "${TMPDIR:-/tmp}/verify-dmg.XXXXXXXX")
volume=""
cleanup() {
    if [[ -n "$volume" ]]; then diskutil eject "$volume" >/dev/null; fi
    rm -rf "$work"
}
trap cleanup EXIT
diskutil image attach --readOnly --nobrowse --plist "$image" > "$work/mount.plist"
volume=$(python3 - "$work/mount.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    entries = plistlib.load(source)["system-entities"]
[volume] = [entry["mount-point"] for entry in entries if "mount-point" in entry]
print(volume)
PY
)
test "$(readlink "$volume/Applications")" = /Applications
for file in .DS_Store .VolumeIcon.icns .background.tiff; do test -s "$volume/$file"; done
diff -u - <(cd "$volume" && ls -1A | LC_ALL=C sort) <<'FILES'
.DS_Store
.VolumeIcon.icns
.background.tiff
Applications
Tideport.app
FILES
python3 - "$volume/.DS_Store" <<'PY'
from ds_store import DSStore
import sys

with DSStore.open(sys.argv[1], "r") as layout:
    app = layout["Tideport.app"]["Iloc"]
    folder = layout["Applications"]["Iloc"]
    if not (app == (155, 188) and folder == (465, 188) and layout["."]["icvp"]["iconSize"] == 108):
        raise SystemExit("Finder icons do not line up with the install arrow.")
PY
name="Tideport.app"
"$tools/verify-build.sh" "$volume/$name"
ditto "$volume/$name" "$work/$name"
diff -qr --no-dereference "$app" "$work/$name"
"$tools/verify-build.sh" "$work/$name"
