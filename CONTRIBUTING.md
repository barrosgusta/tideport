# Contributing to Tideport

[Report a problem or propose an improvement](https://github.com/barrosgusta/tideport/issues/new/choose) with reproducible steps and synthetic data. Use [private reporting](SECURITY.md) for security issues. Review the [roadmap](ROADMAP.md) before starting a large change.

## Workflow

Follow the [engineering guidelines](https://github.com/barrosgusta/engineering-guidelines). The product is **Tideport** and the repository is **tideport**. Write public documentation and Git messages in English.

1. Branch from current `main`. Use `feat/short-description`, `fix/sidebar-width` or another [supported prefix](https://github.com/barrosgusta/engineering-guidelines/blob/main/git-workflow.md).
2. Keep commits focused and buildable. Use [Conventional Commits](https://github.com/barrosgusta/engineering-guidelines/blob/main/commit-conventions.md) for commits and PR titles, for example `fix(layout): keep transfer controls visible`. Explain incompatible changes and migration steps.
3. Include regression tests, user impact, manual checks, remaining gaps and rollback steps in the PR. For visual changes include before and after images. Review the diff, resolve conversations and squash after all required checks pass.

## Apple API review

Follow the [shared API review](https://github.com/barrosgusta/engineering-guidelines/blob/main/api-review.md) for every change involving a system feature. First check the [latest Apple frameworks](https://developer.apple.com/documentation/updates), [macOS release notes](https://developer.apple.com/documentation/macos-release-notes) and [Xcode release notes](https://developer.apple.com/documentation/xcode-release-notes). Search adjacent frameworks for a newer native API and check its availability in the installed SDK. For UI work, compare against the current [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/).

Prefer the newest suitable public API. Keep the supported deployment target unless a change is deliberate. Gate newer features at compile time when needed and at runtime using availability checks. Verify the native path and fallback separately. Include the Apple references, OS and SDK versions, decision, verification and any test gaps in the PR.

## Build

Use Xcode 27 with Swift 6.4, arm64 Homebrew, and libtorrent-rasterbar 2.1.x. Development has been tested with libtorrent 2.1.3, Boost 1.92 and OpenSSL 4. Open `Package.swift` in Xcode and select the Tideport scheme, or run the following from this directory.

```sh
brew install boost libtorrent-rasterbar
swift build
swift build --show-bin-path
```

The Swift package also accepts extracted dependencies at `.deps/boost`, `.deps/libtorrent-rasterbar` and `.deps/openssl`. Packaging embeds the required dynamic libraries. The installed app does not require Homebrew.

Running the regular app can use the real library. For verification use the isolated tests and smoke command below. Start with a fresh build output directory.

## Build isolation

Run `./build.sh` to keep one local `build/development/Tideport Dev.app` for interactive work. The script refuses to overwrite it. Quit and archive a previous build before replacing it. Use `./build.sh --check` for disposable tests. Compiling with SwiftPM's release optimization alone does not create a distribution app.

| Setting | Local app | Distribution |
| --- | --- | --- |
| App and preferences domain | `io.github.barrosgusta.Tideport.Dev` | `io.github.barrosgusta.Tideport` |
| Widget | `io.github.barrosgusta.Tideport.Dev.Activity` | `io.github.barrosgusta.Tideport.Activity` |
| Live Activity scheme | `tideport-dev-activity` | `tideport-activity` |
| Library under Application Support and default folder under Downloads | `Tideport Dev` | `Tideport` |

Only the release app registers magnet links and torrent files. Unbundled SwiftPM runs also use the development folders. An explicit save path can still point anywhere, so use disposable data. The screenshot app keeps its own sample identity. Login and notification integration remain restricted to the distributed app.

Follow the [macOS isolation guide](https://github.com/barrosgusta/engineering-guidelines/blob/main/platforms/macos.md#isolate-development-builds). The read-only `python3 Tools/registrations.py` check compares extension registrations, host identities and loose release widgets under `build/`. It supplements PlugInKit with a streamed Launch Services diagnostic when available because an old volume path can be absent from current matches. If it reports a conflict, inspect the exact path, eject old installers and archive verified workspace copies. Preserve the installed app and unrelated registrations. These diagnostics run only on the build Mac.

## Local checks

Stage newly added documentation and images before running the path check. Use Python 3.10+ for the repository scripts.

```sh
python3 Tools/guidelines/check.py
python3 Tools/check-screenshots.py
git diff --cached --check
swift format lint -r --strict --configuration .swift-format Sources Tests Tools Packaging
TIDEPORT_SNAPSHOTS="$PWD/build/screens" swift test -c release -Xswiftc -warnings-as-errors
python3 -B -m unittest discover -s Tools
TIDEPORT_SNAPSHOTS="$PWD/build/screens" ./build.sh --check
```

Tests use disposable profiles, synthetic data, a loopback tracker, and two local libtorrent sessions. They cover metadata previews, v1/v2/hybrid file selection, byte comparison, relaunch, duplicate handling, category creation, watch folders, damaged resume files, drive recovery, storage and battery pauses, schedule boundaries, notification transitions, Dock progress and resizing. Automation tests cover a local HTTP feed, cross-feed duplicates, paused and resumed automation, watched-folder rules, Smart Folders, and completion moves with and without conflicts. The build check runs the development bundle with a temporary home at the welcome screen, inspects loaded libraries and quits that process. Cleanup unregisters only the temporary app launched by this check and removes the staging directory. The render test hosts the real SwiftUI card offscreen and compares the central progress track at 12% and 87% in light and dark mode. This verifies drawing separately from system presentation.

Network tests use two isolated libtorrent sessions and a simulated interface inventory. They check the loopback listener before and after a disconnect, confirmation after a tunnel name is reused, manual stops, interrupted HTTP requests, RSS, file integrity, relaunch and recovery. They cannot verify a VPN provider or DNS behavior.

For a hands-on VPN check, use a disposable profile and controlled peers on a test machine. Identify the tunnel, select it in Connection settings and apply. Disconnect the test VPN during a transfer, check that transfers and uploads pause, then reconnect. Verify that Tideport waits for confirmation and that an individually stopped transfer remains stopped. Repeat with the window closed and after relaunch. Check the egress path independently if the VPN leaves its interface active.

Live Activity tests cover privacy, final content, stall recovery, menu modes, permission changes, expired controls, title and control links and targeted pause and resume using a local-only session. On macOS 27.3 or later, test controls from an expanded system activity in a packaged app as well. Calling an intent directly can't verify system delivery.

For packaging changes also verify the [DMG](RELEASING.md). CI checks local links, PR naming, screenshots, lint, loopback tests, the app bundle and the installer. Run `bash Tools/check-public.sh` to recheck public access and the current download. This network check also runs weekly. The offline checker and its license are copied from [engineering-guidelines](https://github.com/barrosgusta/engineering-guidelines/tree/main/tools).

## Native screenshots

On a 2× display, run `Tools/capture-windows.sh` in a graphical session with permission for window capture. Leave the sample window in front. For local bottles on a removable disk, run `TIDEPORT_SAMPLE_APP="$PWD/build/development/Tideport Dev.app" Tools/capture-windows.sh` after `./build.sh` so the sample app can load its libraries from its own bundle. The tool uses a temporary build, a separate bundle identifier, six synthetic transfers and two sample rules from [SampleLibrary.swift](Tests/TideportTests/SampleLibrary.swift). It starts no live transfers. The remote viewer capture loads the bundled HTML, CSS and JavaScript in a temporary WebKit window with a synthetic snapshot. It opens no listener and issues no credentials. Output goes to a new folder under `build/`.

| View | Size in points | Selection |
| --- | --- | --- |
| `transfers` | 1140 × 774 | All Transfers with speed history |
| `transfers-narrow` | 770 × 700 | All Transfers in compact layout |
| `automation` | 960 × 700 | Rules with an RSS rule and a Smart Folder |
| `menu-bar` | 300 × content height | Fallback dashboard with active transfers and two recent completions |
| `live-activity` | 312 × content height | The extension’s download card at the observed macOS 27.3 scale, showing two of five downloads |
| `connection` | 620 × 664 | Connection settings with an unavailable sample tunnel |

The tool captures the active window with `screencapture -l` in English, light and dark modes. Follow the [native window guide](https://github.com/barrosgusta/engineering-guidelines/blob/main/screenshots.md) for manual captures. Inspect both appearances at README size, including the title bar, controls, rounded corners, transparency and full shadow. Check for personal data. Copy only reviewed original PNGs into [docs/screenshots](docs/screenshots) using `<view>-light.png` and `<view>-dark.png`. Offscreen test images stay in `build/screens`.

Check resizing at minimum and normal widths, keyboard navigation, accessibility labels, and empty and error states when relevant. Refresh the [social preview](docs/social-preview.png) with `xcrun swift Tools/SocialPreview.swift "build/development/Tideport Dev.app" build/development/social-preview.png`. Review it before copying the result and updating the repository’s social preview.
