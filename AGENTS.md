# Working on Tideport

Follow [CONTRIBUTING.md](CONTRIBUTING.md) and the [shared guidelines](https://github.com/barrosgusta/engineering-guidelines). Public docs and engineering discussions use English.

- Before choosing or changing an Apple API, check the latest Apple Developer documentation, platform and Xcode release notes, and the installed SDK declarations. Follow the [Apple API review](CONTRIBUTING.md#apple-api-review) and record the decision and fallback in the PR.
- Keep SwiftUI and macOS lifecycle in `Sources/Tideport`, actor-owned state in `Sources/TransferCore` and libtorrent calls in `Sources/TorrentBridge`. Preserve the direct engine integration. Keep the reference fork separate.
- Preserve `io.github.barrosgusta.Tideport`, profile compatibility, manual stop semantics, GPL terms, the OpenSSL exception and dependency notices. Use temporary profiles, loopback peers and synthetic feeds. Keep real downloads, accounts and user defaults out of tests.
- From the root run `python3 Tools/guidelines/check.py`, `python3 Tools/check-screenshots.py`, `swift format lint -r --strict --configuration .swift-format Sources Tests Tools Packaging` and `TIDEPORT_SNAPSHOTS="$PWD/build/screens" swift test -c release -Xswiftc -warnings-as-errors`. Review the staged diff and run `git diff --cached --check`.
- Use `./build.sh build/check` in a fresh directory and `xcrun swift Tools/SmokeTest.swift build/check/Tideport.app` for isolated launch verification. Leave running installations alone. Capture documentation windows only in a graphical session with sample data.
- Keep build products, signing material and captures under review outside Git. See [RELEASING.md](RELEASING.md) for package verification. Publish releases only when authorized.
