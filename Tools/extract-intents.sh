#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# SwiftPM and the standalone widget build don't run Xcode's intent extraction phase.
set -euo pipefail
app=$1
plugin="$app/Contents/PlugIns/TideportActivity.appex"
work=$(mktemp -d "${TMPDIR:-/tmp}/tideport-intents.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
source_file="$PWD/Sources/Tideport/DownloadActivity.swift"
printf '%s\n' "$source_file" > "$work/sources"
printf '%s\n' '["AppIntent","LiveActivityIntent"]' > "$work/protocols.json"
xcode=$(xcodebuild -version | awk '/Build version/ {print $3}')
sdk=$(xcrun --show-sdk-path)
toolchain=$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")

extract_intents() {
    local contents="$1/Contents" module="$2" minimum identifier
    minimum=$(plutil -extract LSMinimumSystemVersion raw "$contents/Info.plist")
    identifier=$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")
    mkdir -p "$contents/Resources"
    xcrun swiftc -typecheck -parse-as-library -swift-version 6 -whole-module-optimization \
        -target "arm64-apple-macos$minimum" -module-name "$module" \
        -const-gather-protocols-list "$work/protocols.json" \
        -emit-const-values-path "$work/$module.swiftconstvalues" "$source_file"
    printf '%s\n' "$work/$module.swiftconstvalues" > "$work/constants"
    xcrun appintentsmetadataprocessor --toolchain-dir "$toolchain" --module-name "$module" \
        --sdk-root "$sdk" --xcode-version "$xcode" --platform-family macOS --deployment-target "$minimum" \
        --bundle-identifier "$identifier" --output "$contents/Resources" --target-triple "arm64-apple-macos$minimum" \
        --source-file-list "$work/sources" --swift-const-vals-list "$work/constants" \
        --compile-time-extraction --deployment-aware-processing --no-app-shortcuts-localization
}
extract_intents "$app" Tideport
extract_intents "$plugin" TideportActivity
