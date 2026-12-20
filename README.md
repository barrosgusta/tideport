# Tideport

A native BitTorrent client for Apple silicon Macs running macOS 27 or later. Tideport 0.6.0 uses SwiftUI and embeds libtorrent directly. There is no Qt runtime, Web UI server, or background qBittorrent process.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/dark.png">
  <img src="docs/light.png" alt="Tideport transfer list with download and upload history, using sample data">
</picture>

The screenshots use synthetic transfers. [See the narrow layout](docs/narrow.png).

## New in 0.6.0 · Smart downloads and automation

Open **Automation** in the sidebar. Rules start disabled. Use **Preview Matches** to check current transfers and cached feed articles without contacting peers or adding anything.

<img src="docs/rule.png" alt="Download rule matching Fedora releases from RSS and excluding beta articles" width="440" align="right">

- **Download rules** can target a source, specific watched folder or feed. Match all or any inclusions by name, extension or size. Exclusions always veto a match. Unknown sizes need metadata.
- **Actions** set a category, download folder, tags, queue position and download schedule. Rules run in list order. Later settings win and tags accumulate. Use the options menu to reorder rules.
- **Manual imports** offer **Apply Rules** and **Undo Rules** in the Add sheet. Preview files first to use metadata conditions. Batch and watched imports apply enabled rules automatically.
- **Smart Folders** track matching transfers without moving files. Try “Size above MiB” with 1024, “Added within days” with 2, or “Inactive for days” with 7. Search narrows the results. Older transfers can lack source history.
- **Schedules** use local weekdays and times. Right-click a transfer and choose **Download Schedule…**. Overnight windows use the start day. Manual stops, battery and storage holds take precedence. Seeding can continue outside a window.
- **On completion** can move a new download, notify you or show it in Finder. A conflicting move leaves existing files in place. Editing a rule affects future imports. Existing transfers keep their assigned actions.
- **Pause Automation** in the menu bar or Automation view suspends rules, feed polling, watched imports, download schedule changes and pending completion actions. Active transfers and scheduled speed limits continue. **History** shows the latest 300 events.

<br clear="right">

### Automatic RSS downloads

Enable RSS processing in **Settings → Downloads** and choose a refresh interval. Subscribe under **RSS Feeds**, then create an RSS rule and explicitly enable **Automatically download new matches**. Tideport checks feeds while running, including in the menu bar. Only use trusted feeds. Metadata requests can contact remote servers and peers.

The first successful scan after subscription, an automatic RSS rule change or resuming automation records existing articles and skips them. Subsequent checks use article identifiers, links, recognizable publication dates and imported torrent hashes. Articles with unstable identifiers and missing dates can look new. Matching uses article titles and, when needed, torrent metadata. Tideport limits automatic processing to 25 candidates per feed per refresh. Review failed or skipped items in History and add them manually from RSS Feeds.

## macOS integration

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

The app reads 0.4 and 0.5 profiles directly. It keeps a backup of the library index and each saved resume file. Damaged originals are preserved under `Damaged` during repair. These copies are on the same disk and cover metadata only. Keep separate backups of important downloads.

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

Tests use disposable profiles, synthetic data, a loopback tracker, and two local libtorrent sessions. They cover metadata previews, v1/v2/hybrid file selection, byte comparison, relaunch, duplicate handling, category creation, watch folders, damaged resume files, drive recovery, storage and battery pauses, schedule boundaries, notification transitions, Dock progress and resizing. Automation tests cover a local HTTP feed, cross-feed duplicates, paused and resumed automation, watched-folder rules, Smart Folders, and completion moves with and without conflicts. The optional smoke test briefly opens the ad hoc app at its welcome screen, inspects loaded libraries, then quits that process.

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

This is an early independent client. Automatic migration from qBittorrent, search plugins and automatic updates remain future work. Internet swarm behavior and large real-world libraries still need field testing.

## Origins and license

The SwiftUI interface and parts of the tests and packaging descend from the [macOS reference branch](https://github.com/barrosgusta/qBittorrent/tree/6c73e249e72c5ec083dc132741a0a6906d11eda5/src/mac). Tideport has a separate repository, identity and engine implementation.

Source is distributed under GPL-2.0-or-later with the OpenSSL exception in [COPYING](COPYING). See [AUTHORS](AUTHORS), the [GPL text](COPYING.GPLv2), and the [libtorrent and Boost](Packaging/libtorrent-LICENSE.txt) and [OpenSSL](Packaging/OpenSSL-LICENSE.txt) notices.
