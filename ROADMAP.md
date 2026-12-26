# Tideport roadmap

## Shipped as pre-releases

| Release | What you can try |
| --- | --- |
| [v0.9.0-beta.2](https://github.com/barrosgusta/tideport/releases/tag/v0.9.0-beta.2) | Mac-approved Controller role, individual and bulk pause and resume, speed presets and local action history |
| [v0.9.0-beta.1](https://github.com/barrosgusta/tideport/releases/tag/v0.9.0-beta.1) | Read-only browser dashboard, one-time pairing, Mac approval and access revocation |
| [v0.8.0-beta.5](https://github.com/barrosgusta/tideport/releases/tag/v0.8.0-beta.5) | Wider Live Activity with larger text, a combined count and a fix for disappearing Resume controls |
| [v0.8.0-beta.4](https://github.com/barrosgusta/tideport/releases/tag/v0.8.0-beta.4) | Independent Live Activities, native sailboat commands, progress bars, transfer selection and brief stall recovery |
| [v0.8.0-beta.3](https://github.com/barrosgusta/tideport/releases/tag/v0.8.0-beta.3) | Pause and resume from Live Activities, permission updates, VoiceOver labels and final download status |
| [v0.8.0-beta.2](https://github.com/barrosgusta/tideport/releases/tag/v0.8.0-beta.2) | Native Live Activities, category labels and fixes for window focus and compact rows |
| [v0.8.0-beta.1](https://github.com/barrosgusta/tideport/releases/tag/v0.8.0-beta.1) | Live menu bar activity, quick controls, private transfer names and silent startup at login |
| [v0.7.0-beta.1](https://github.com/barrosgusta/tideport/releases/tag/v0.7.0-beta.1) | Network interface selection, automatic pause on disconnect and confirmation before resuming |
| [v0.6.1-beta.1](https://github.com/barrosgusta/tideport/releases/tag/v0.6.1-beta.1) | More room for the installer in Finder, live free-space checks and a cleaner transfer table |
| [v0.6.0](https://github.com/barrosgusta/tideport/releases/tag/v0.6.0) | Download rules, RSS automation, Smart Folders, schedules and completion actions |
| [v0.5.0](https://github.com/barrosgusta/tideport/releases/tag/v0.5.0) | Menu bar and Dock controls, notifications, recovery and low-storage protection |
| [v0.4.0](https://github.com/barrosgusta/tideport/releases/tag/v0.4.0) | Independent SwiftUI app with embedded libtorrent, metadata previews and selective downloads |

## 0.9 · Remote access

Every new pairing defaults to Viewer. The Mac decides which commands a Controller can use. Remote access must never override a manual stop, VPN hold, schedule or storage safeguard.

| Milestone | Scope |
| --- | --- |
| 0.9.0-beta.1 · Shipped | [Read-only viewer](docs/remote-viewer.md), loopback and private HTTPS connectivity, QR or code pairing, approval on the Mac, hidden titles and per-browser revocation |
| 0.9.0-beta.2 · Shipped | [Viewer and Controller roles](docs/remote-viewer.md#roles-and-controls), individual and bulk pause and resume, alternative speed limits, safeguard messages and local action history |
| 0.9.0-beta.3 · Proposed | Remote imports with previews, duplicate and free-space checks, and destinations approved on the Mac |
| 0.9.0-beta.4 · Proposed | Sleep and reconnect behavior, VPN coexistence, session and permission review, physical device testing and large libraries |

Public internet hosting, remote file deletion and remote network configuration are outside this series.

## Candidates for future releases

These are proposals. Priorities and version assignments can change.

| Target | Possible scope |
| --- | --- |
| 0.10 | Profile migration, localization and performance with large libraries |
| 1.0 | Developer ID signing, notarization, verified updates and documented recovery |

[Suggest a use case](https://github.com/barrosgusta/tideport/issues/new/choose) or read the [release process](RELEASING.md).
