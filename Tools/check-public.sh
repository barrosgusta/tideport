#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Run from the repository root. Use the public URLs advertised by this revision.
set -euo pipefail
root=https://github.com/barrosgusta/tideport
download=$(grep -Eo 'https://github.com/barrosgusta/tideport/releases/download/v[0-9.]+(-beta\.[0-9]+)?/Tideport-[0-9.]+(-beta\.[0-9]+)?-macOS-arm64\.dmg\)' README.md | sed 's/)$//')
tag=${download%/*}
tag=${tag##*/}
file="Tideport-${tag#v}-macOS-arm64.dmg"
[[ "$download" == "$root/releases/download/$tag/$file" ]]
grep -Fq "($download.sha256)" README.md
grep -Fq "($root/releases/tag/$tag)" README.md
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
fetch() {
    curl -q --proto '=https' --fail --silent --show-error --location --retry 3 --max-time 90 -o "$2" "$1"
}
for page in "$root" "$root/releases" "$root/releases/tag/$tag" https://github.com/barrosgusta/engineering-guidelines; do
    echo "Checking $page"
    fetch "$page" /dev/null
done
fetch "$download" "$file"
fetch "$download.sha256" "$file.sha256"
shasum -a 256 "$file" | cmp - "$file.sha256"
echo "$file matches the published SHA-256."
