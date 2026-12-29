# Tideport

A native BitTorrent client for macOS. Preview files, choose what to download and automate new transfers with RSS and watched folders. Built with SwiftUI and libtorrent.

**[Download Tideport v0.9.0-beta.2 (DMG)](https://github.com/barrosgusta/tideport/releases/download/v0.9.0-beta.2/Tideport-0.9.0-beta.2-macOS-arm64.dmg)** · [SHA-256](https://github.com/barrosgusta/tideport/releases/download/v0.9.0-beta.2/Tideport-0.9.0-beta.2-macOS-arm64.dmg.sha256) · [Release notes](https://github.com/barrosgusta/tideport/releases/tag/v0.9.0-beta.2) · [Report an issue](https://github.com/barrosgusta/tideport/issues/new/choose)

**Pre-release** · Apple silicon · macOS 27 or later · Ad hoc signed, without Apple notarization

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/transfers-dark.png">
  <img src="docs/screenshots/transfers-light.png" alt="Tideport showing six sample transfers, categories and a graph of download and upload speeds">
</picture>

## Install

1. Download the DMG and its checksum to the same folder. In that folder run `shasum -a 256 -c Tideport-0.9.0-beta.2-macOS-arm64.dmg.sha256`. Check for `OK`.
2. Quit Tideport, including the menu bar app, before upgrading. Back up important downloads and your library.
3. Open the DMG, drag **Tideport** to **Applications** and eject the disk image. macOS may block this pre-release. The installed app includes libtorrent and runs without Homebrew, Qt or a separate server.

Open a torrent file or paste a magnet link. Choose the files, destination and category before starting the transfer. Magnet previews contact peers. All screenshots use synthetic data.

## Remote access

Open **Settings → Remote**, enable remote access and choose **Pair Browser**. Enter the code in the browser and compare the four digits on both screens. The Mac approves each tab as a **Viewer** by default. Choose **Controller** to allow changes.

- Viewers can check speeds, progress, remaining time and pause reasons. Transfer names start hidden for both roles.
- Controllers can pause and resume individual transfers or groups, and switch between regular and alternative speed limits. **Resume All** only restarts transfers paused remotely during the current run. Local stops stay stopped.
- Change a role, revoke access or review the last 50 remote actions in Settings. Network confirmation, storage safeguards and schedules stay on the Mac.

Remote access starts off. Try it locally, use an SSH tunnel on another computer, or pair a phone over a trusted private HTTPS proxy. [Connection guide and permission details](docs/remote-viewer.md).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/remote-viewer-dark.png">
  <img src="docs/screenshots/remote-viewer-light.png" width="480" alt="Controller dashboard with group actions, a speed switch and three sample transfers">
</picture>

## Network interface controls

Open **Settings → Connection** and choose a network interface, then click **Apply**. **Any interface** is the default, including for existing libraries. To use a VPN, connect it first and identify its interface in your VPN app or macOS network settings. Several services can create tunnels with names like `utun4`.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/connection-dark.png">
  <img src="docs/screenshots/connection-light.png" alt="Connection settings showing transfers paused while the selected tunnel is unavailable">
</picture>

- Tideport asks [libtorrent](https://libtorrent.org/reference-Settings.html) to use the selected device for listening and outgoing peer connections. If that interface disappears, loses its address or changes identity, Tideport pauses the session, including seeding and forced transfers.
- When the interface returns, verify the connection and click **Resume** in the transfer window, menu bar or Connection settings. Tunnel names can be reused, so a saved tunnel also needs confirmation after launching Tideport. Manually stopped transfers stay stopped. If the name changed, choose the new interface and click **Apply**.
- Local torrent files and magnets still work. While an interface is selected, Tideport disables local peer discovery and automatic port forwarding. It suspends RSS refreshes and HTTP(S) torrent imports because they use a separate network client. Choosing **Any interface** explicitly restores normal routing and your saved settings.

**Privacy limits.** Tideport can detect interface changes, but it cannot verify the VPN provider, encryption, public IP or DNS route. A tunnel can remain up after a VPN stops carrying traffic. Data in flight may continue before a change is detected. Use your VPN’s own network lock if you need system-wide protection.

## Smart downloads and automation

Open **Automation** in the sidebar. Rules start disabled. Use **Preview Matches** to check current transfers and cached feed articles without contacting peers or adding anything.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/automation-dark.png">
  <img src="docs/screenshots/automation-light.png" alt="An enabled RSS download rule for Linux releases and a Smart Folder for large downloads">
</picture>

- **Download rules** can target a source, specific watched folder or feed. Match all or any inclusions by name, extension or size. Exclusions always veto a match. Unknown sizes need metadata.
- **Actions** set a category, download folder, tags, queue position and download schedule. Rules run in list order. Later settings win and tags accumulate. Use the options menu to reorder rules.
- **Manual imports** offer **Apply Rules** and **Undo Rules** in the Add sheet. Preview files first to use metadata conditions. Batch and watched imports apply enabled rules automatically.
- **Smart Folders** track matching transfers without moving files. Try “Size above MiB” with 1024, “Added within days” with 2, or “Inactive for days” with 7. Search narrows the results. Older transfers can lack source history.
- **Schedules** use local weekdays and times. Right-click a transfer and choose **Download Schedule…**. Overnight windows use the start day. Manual stops, battery and storage holds take precedence. Seeding can continue outside a window.
- **On completion** can move a new download, notify you or show it in Finder. A conflicting move leaves existing files in place. Editing a rule affects future imports. Existing transfers keep their assigned actions.
- **Pause Automation** in the menu bar or Automation view suspends rules, feed polling, watched imports, download schedule changes and pending completion actions. Active transfers and scheduled speed limits continue. **History** shows the latest 300 events.

### Automatic RSS downloads

Enable RSS processing in **Settings → Downloads** and choose a refresh interval. Subscribe under **RSS Feeds**, then create an RSS rule and explicitly enable **Automatically download new matches**. Tideport checks feeds while running, including in the menu bar. Only use trusted feeds. Metadata requests can contact remote servers and peers.

The first successful scan after subscription, an automatic RSS rule change or resuming automation records existing articles and skips them. Subsequent checks use article identifiers, links, recognizable publication dates and imported torrent hashes. Articles with unstable identifiers and missing dates can look new. Matching uses article titles and, when needed, torrent metadata. Tideport limits automatic processing to 25 candidates per feed per refresh. Review failed or skipped items in History and add them manually from RSS Feeds.

## macOS integration

### Live Activities

If an upgrade still shows the narrow card, macOS may have kept the previous widget running. Save your work and sign out of macOS and back in when convenient. Quitting Tideport alone can leave the widget process running.

On macOS 27.3 or later, enable Live Activities during setup or turn on **Settings → macOS → Show downloads as a Live Activity**. Expand the indicator in the menu bar to see download progress, speed and time remaining.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/live-activity-dark.png">
  <img src="docs/screenshots/live-activity-light.png" width="358" alt="Live Activity showing two of five downloads, with Pause at 73% and Resume at 42%">
</picture>

- Click a title to select the transfer in Tideport. Click **Pause** to keep it on the card for **Resume**. A click can bring this ad hoc build to the front.
- The card shows up to two downloads. **2 of 5 downloads** means three more are in Transfers. Seeding and transfers stopped outside the card are excluded.
- A brief stall keeps a download visible for up to 15 seconds. When downloads finish, the card shows a short confirmation without filenames or controls. If you dismiss the card, use Transfers to resume.
- Turn on **Hide transfer names in the menu bar and Live Activities** to use numbered labels on the card and dashboard, including VoiceOver labels. The main window, Finder and notification previews can still display filenames.

Live Activities work independently of the sailboat menu. Leave a window open if background transfers are off. Tideport follows **System Settings → Menu Bar → Live Activities** and preserves your choice across upgrades. The preview uses the extension’s SwiftUI view with sample data.

### Menu bar and background transfers

Turn on **Settings → macOS → Continue transfers in the menu bar** to keep transfers, watched folders, RSS and schedules running after the last window closes. **Quit Tideport** saves progress and stops the engine.

When Live Activities are on, click the sailboat to open Transfers, add a torrent or magnet, pause or resume all transfers, change speed limits, manage automation or open Settings. The sailboat counts transfers sending or receiving data and hides the count while a Live Activity is visible. You can also show compact speeds in bytes per second.

<details>
<summary>Menu bar dashboard when Live Activities are off or unavailable</summary>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menu-bar-dark.png">
  <img src="docs/screenshots/menu-bar-light.png" width="346" alt="Fallback dashboard with two active transfers, both speeds and two recent completions">
</picture>

Click a row to select it in Transfers. Hover, use keyboard focus or open its contextual menu to pause, resume or reveal files in Finder. Expand **Other transfers** for paused and queued items. **More (…)** includes magnets, bulk controls, speed limits, automation and settings.

</details>

- **Show Transfers** (⌘0) restores the window, clears the search and selects **All Transfers**. You can hide the Dock icon when both Transfers and Settings close. **Start in the menu bar at login** starts the installed app silently after first-run setup. These options are off by default.
- On wake, Tideport rechecks the selected network interface and mounted drives. Review any connection, storage or recovery warnings before resuming.
- Use the Dock shortcut menu to pause, resume or add a magnet. The badge counts active downloads. The progress bar weights them by selected size.
- Right-click a completed file in the inspector for Quick Look, Open or Show in Finder.
- Enable battery pausing or prevent idle sleep during active downloads. Automatic resume respects manual stops and storage holds.
- Choose **Settings → Speed** for scheduled alternative limits. Overnight windows follow the selected start days. Manual overrides last until the next boundary or restart.

### Storage and recovery

**Add Torrent** refreshes free space every three seconds while active and when you return from Finder. If your selection is too large for the save, temporary or completion folder, Tideport shows how much more space you need. Free space, choose another folder or deselect files to enable **Add**.

If a magnet shows **Size unknown**, use **Preview Files** to check the size before adding it. You can skip the preview, but Tideport then cannot check the full download size in advance.

**Settings → Storage** reserves 512 MiB by default. Tideport samples free space during transfers, allows for data in flight and pauses affected downloads when space runs low. It resumes after space recovers. Other apps can still consume disk space between checks.

Open **Recovery** in the sidebar if a transfer cannot be restored. You can retry, restore its backup, or select a matching original torrent. A backup or file repair leaves the transfer stopped for review. Repair from a torrent resets file selection. Check priorities before resuming. Reconnect missing external drives at their original locations.

The app reads 0.4 and 0.5 profiles directly. It keeps a backup of the library index and each saved resume file. Damaged originals are preserved under `Damaged` during repair. These copies are on the same disk and cover metadata only. Keep separate backups of important downloads.

## Adding and managing transfers

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/transfers-narrow-dark.png">
  <img src="docs/screenshots/transfers-narrow-light.png" alt="The compact transfer list keeps controls and progress visible in a narrow window">
</picture>

- Open a torrent file, drag in a batch, or paste a magnet or torrent URL. Preview files, select what to keep, check available space, and choose a destination. Previewing a magnet contacts peers.
- Choose **Category → New Category…** while adding a transfer. Give it a folder to change the destination or leave the folder blank to keep the current one. The category appears beside the status in both layouts. Enabling the Category column moves it into that column in the wide table.
- Inspect files, peers, pieces and trackers. Set priorities, queue positions, seeding limits, and normal or alternative rate limits.
- Manage watched folders, enable RSS in Settings, create torrents, or continue transfers from the menu bar.

Tideport has its own library at `~/Library/Application Support/Tideport` and defaults to `~/Downloads/Tideport`. It leaves qBittorrent profiles alone. Avoid using two clients to write to the same download. Keep the profile private because it can contain file paths, peer addresses, and tracker URLs.

## Build and test

Use Xcode 27 with Swift 6.4 (Xcode 27.3 or later for Live Activities), arm64 Homebrew and libtorrent-rasterbar 2.1.x. Open `Package.swift` in Xcode or run these commands in a fresh checkout.

```sh
brew install boost libtorrent-rasterbar
swift build
TIDEPORT_SNAPSHOTS="$PWD/build/screens" swift test -c release -Xswiftc -warnings-as-errors
```

Run `./build.sh --check` for temporary checks or `./build.sh` for a local **Tideport Dev** app. [Development builds](CONTRIBUTING.md#build-isolation) use separate preferences, a separate library and a separate default download folder.

[Contributing and screenshots](CONTRIBUTING.md) · [Build the installer](RELEASING.md) · [Roadmap](ROADMAP.md) · [Report a security issue](SECURITY.md) · [Engineering guidelines](https://github.com/barrosgusta/engineering-guidelines)

## How it works

- [Tideport](Sources/Tideport) owns the SwiftUI windows, menus, inspector and macOS lifecycle. A [sandboxed WidgetKit extension](Packaging/LiveActivity.swift) displays progress from the app without running another transfer engine.
- [TransferCore](Sources/TransferCore) serializes work on an engine actor. It stores app metadata in an atomic library index and uses libtorrent resume data per transfer. It checks for changes once a second in front or when an interface is selected, and every five seconds otherwise in the background. Unchanged snapshots skip list replacement.
- [TorrentBridge](Sources/TorrentBridge) adapts libtorrent’s C++ API to Swift through Objective-C++. It consumes state updates and asynchronous resume alerts, keeps metadata previews outside the transfer list, and flushes resume data on quit.

This is an early independent client. Automatic migration from qBittorrent, search plugins and automatic updates remain future work. Internet swarm behavior and large real-world libraries still need field testing.

## Origins and license

The SwiftUI interface and parts of the tests and packaging descend from the [macOS reference branch](https://github.com/barrosgusta/qBittorrent/tree/6c73e249e72c5ec083dc132741a0a6906d11eda5/src/mac). Tideport has a separate repository, identity and engine implementation.

Source is distributed under GPL-2.0-or-later with the OpenSSL exception in [COPYING](COPYING). See [AUTHORS](AUTHORS), the [GPL text](COPYING.GPLv2), and the [libtorrent and Boost](Packaging/libtorrent-LICENSE.txt) and [OpenSSL](Packaging/OpenSSL-LICENSE.txt) notices.

The shared repository checker in [Tools/guidelines](Tools/guidelines) carries its own [MIT notice](Tools/guidelines/LICENSE).
