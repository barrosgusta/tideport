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
python3 - "$volume" <<'PY'
from pathlib import Path
import re
import subprocess
import sys

from ds_store import DSStore

volume = Path(sys.argv[1])
with DSStore.open(str(volume / ".DS_Store"), "r") as layout:
    bounds = layout["."]["bwsp"]["WindowBounds"]
    _, _, width, height = map(int, re.findall(r"-?\d+", bounds))
    # macOS 27 can keep these bars visible despite the image's hidden-bar flags.
    title_and_tabs, path_and_status = 68, 56
    if width != 620 or height - title_and_tabs - path_and_status < 360:
        raise SystemExit(f"Finder window {bounds} clips the 620 × 360 installer layout.")
    view = layout["."]["icvp"]
    if view["scrollPositionX"] or view["scrollPositionY"] or not view["labelOnBottom"]:
        raise SystemExit("Finder must open at the top left with labels below the icons.")
    app = layout["Tideport.app"]["Iloc"]
    folder = layout["Applications"]["Iloc"]
    if not (app == (155, 188) and folder == (465, 188) and view["iconSize"] == 108):
        raise SystemExit("Finder icons do not line up with the install arrow.")

info = subprocess.check_output(
    ["tiffutil", "-info", volume / ".background.tiff"], stderr=subprocess.STDOUT, text=True
)
sizes = re.findall(r"Image Width: (\d+) Image Length: (\d+)", info)
for scale in (1, 2):
    if (str(width * scale), str(height * scale)) not in sizes:
        raise SystemExit(f"Missing {scale}× Finder background for {width} × {height} window.")
PY
name="Tideport.app"
"$tools/verify-build.sh" "$volume/$name"
ditto "$volume/$name" "$work/$name"
diff -qr --no-dereference "$app" "$work/$name"
"$tools/verify-build.sh" "$work/$name"
