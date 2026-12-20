# Tideport

A native BitTorrent client for Apple silicon Macs running macOS 27 or later. Tideport 0.5.0 uses SwiftUI and embeds libtorrent directly. There is no Qt runtime, Web UI server, or background qBittorrent process.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/dark.png">
  <img src="docs/light.png" alt="Tideport transfer list with download and upload history, using sample data">
</picture>

The screenshots use synthetic transfers. [See the narrow layout](docs/narrow.png).

## New in 0.5.0

<img src="docs/menu.png" alt="Menu bar with sample transfers, live speeds, speed limits and pause controls" width="342" align="right">

**Settings → macOS** controls the menu bar, launch at login, Dock progress and notifications. Notification previews can display filenames. Login, notifications, and power options are off by default.

- Manage individual transfers, paste a magnet, open a torrent or switch speed limits from the menu bar.
- Use the Dock shortcut menu to pause, resume or add a magnet. The badge counts active downloads. The progress bar weights them by selected size.
- Right-click a completed file in the inspector for Quick Look, Open or Show in Finder.
- Enable battery pausing or prevent idle sleep during active downloads. Automatic resume respects manual stops and storage holds.
- Choose **Settings → Speed** for scheduled alternative limits. Overnight windows follow the selected start days. Manual overrides last until the next boundary or restart.

<br clear="right">

### Storage and recovery

**Settings → Storage** reserves 512 MiB by default. Tideport samples free space during transfers, allows for data in flight and pauses affected downloads when space runs low. It resumes after space recovers. Other apps can still consume disk space between checks.

Open **Recovery** in the sidebar if a transfer cannot be restored. You can retry, restore its backup, or select a matching original torrent. A backup or file repair leaves the transfer stopped for review. Repair from a torrent resets file selection. Check priorities before resuming. Reconnect missing external drives at their original locations.

The app reads 0.4 profiles directly. It keeps a backup of the library index and each saved resume file. Damaged originals are preserved under `Damaged` during repair. These copies are on the same disk and cover metadata only. Keep separate backups of important downloads.

## Using the app

- Open a torrent file, drag in a batch, or paste a magnet or torrent URL. Preview files, select what to keep, check available space, and choose a destination. Previewing a magnet contacts peers.
- Choose **Category → New Category…** while adding a transfer. Give it a folder to change the destination or leave the folder blank to keep the current one.
- Inspect files, peers, pieces and trackers. Set priorities, queue positions, seeding limits, and normal or alternative rate limits.
- Manage watched folders, enable RSS in Settings, create torrents, or continue transfers from the menu bar.

Tideport has its own library at `~/Library/Application Support/Tideport` and defaults to `~/Downloads/Tideport`. It leaves qBittorrent profiles alone. Avoid using two clients to write to the same download. Keep the profile private because it can contain file paths, peer addresses, and tracker URLs.

## Build

Use Xcode 27 with Swift 6.4, arm64 Homebrew, and libtorrent-rasterbar 2.1.x. Development has been tested with libtorrent 2.1.3, Boost 1.92 and OpenSSL 4. Open `Package.swift` in Xcode and select the Tideport scheme, or run the following from this directory.

```sh
brew install boost libtorrent-rasterbar
swift build
swift run Tideport
```

The Swift package also accepts extracted dependencies at `.deps/boost`, `.deps/libtorrent-rasterbar` and `.deps/openssl`. Packaging embeds the required dynamic libraries. The installed app does not require Homebrew.

## Verify

```sh
TIDEPORT_SNAPSHOTS="$PWD/build/screens" swift test -c release -Xswiftc -warnings-as-errors
./build.sh
xcrun swift Tools/SmokeTest.swift build/macos/Tideport.app
```

Tests use disposable profiles, synthetic data, a loopback tracker, and two local libtorrent sessions. They cover metadata previews, v1/v2/hybrid file selection, byte comparison, relaunch, duplicate handling, category creation, watch folders, damaged resume files, drive recovery, storage and battery pauses, schedule boundaries, notification transitions, Dock progress and resizing. The optional smoke test briefly opens the ad hoc app at its welcome screen, inspects loaded libraries, then quits that process.

## Drag-to-Applications installer

After building the app, run the following commands to create a versioned DMG and SHA-256 checksum. The scripts check the read-only mounted image, Finder icon placement, Applications link, code signatures and a copy of the bundle. Each build needs a fresh output folder to protect previous builds.

```sh
python3 -m venv build/dmgtools
source build/dmgtools/bin/activate
python -m pip install -r Packaging/requirements.txt
Tools/package-dmg.sh build/macos/Tideport.app build/macos
(cd build/macos && shasum -a 256 -c *.dmg.sha256)
```

Local builds are ad hoc signed. They have no Apple notarization. For Developer ID builds, set `SIGN_IDENTITY` before running both packaging scripts. Notarization and stapling are separate release steps.

## How it works

- [Tideport](Sources/Tideport) owns the SwiftUI windows, menus, inspector and macOS lifecycle.
- [TransferCore](Sources/TransferCore) serializes work on an engine actor. It stores app metadata in an atomic library index and uses libtorrent resume data per transfer. It checks for changes once a second in front and every five seconds in the background. Unchanged snapshots skip list replacement.
- [TorrentBridge](Sources/TorrentBridge) adapts libtorrent’s C++ API to Swift through Objective-C++. It consumes state updates and asynchronous resume alerts, keeps metadata previews outside the transfer list, and flushes resume data on quit.

This is an early independent client. Automatic migration from qBittorrent, RSS automation rules, search plugins and automatic updates remain future work. Internet swarm behavior and large real-world libraries still need field testing.

## Origins and license

The SwiftUI interface and parts of the tests and packaging descend from the [macOS reference branch](https://github.com/barrosgusta/qBittorrent/tree/6c73e249e72c5ec083dc132741a0a6906d11eda5/src/mac). Tideport has a separate repository, identity and engine implementation.

Source is distributed under GPL-2.0-or-later with the OpenSSL exception in [COPYING](COPYING). See [AUTHORS](AUTHORS), the [GPL text](COPYING.GPLv2), and the [libtorrent and Boost](Packaging/libtorrent-LICENSE.txt) and [OpenSSL](Packaging/OpenSSL-LICENSE.txt) notices.
