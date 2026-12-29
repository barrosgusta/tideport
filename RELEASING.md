# Releasing Tideport

## Prepare

Use the [shared release checklist](https://github.com/barrosgusta/engineering-guidelines/blob/main/releases.md). Keep the app name and bundle identifier stable. Update the numeric marketing version and increment the build number in [Info.plist](Packaging/Info.plist). Check the user agent in [TorrentBridge.mm](Sources/TorrentBridge/TorrentBridge.mm). Update affected tests and release notes. Review the release PR, then use a clean checkout of the exact passing main commit.

New test builds use `vMAJOR.MINOR.PATCH-beta.N`, starting at 1. Stable builds use `vMAJOR.MINOR.PATCH`. The previous v0.4.0 through v0.6.0 GitHub pre-releases retain their original tags, filenames and digests.

## Package an Apple silicon pre-release

Use the [build prerequisites and tests](CONTRIBUTING.md). Run from the repository root with a fresh output directory. Increase `BETA_NUMBER` for each new beta of the same version. Only the filename and release metadata use the beta suffix.

```sh
out=build/releases
./build.sh --check
python3 -m venv build/dmgtools
source build/dmgtools/bin/activate
python -m pip install -r Packaging/requirements.txt
./build.sh --check-release
BETA_NUMBER=1 ./build.sh --release "$out"
(cd "$out" && shasum -a 256 -c ./*.dmg.sha256)
```

Use the intended beta number for the final command. The local [development build](CONTRIBUTING.md#build-isolation) cannot pass release verification. Both release commands check for conflicting registrations before assembly and after cleanup. `--check-release` verifies a temporary DMG, including the menu-only fallback with earlier SDKs, and discards it. `--release` requires the Live Activity extension and exports just the verified DMG and checksum. Save build logs separately. A failed check blocks publication even if files exist.

Keep production launches in a disposable environment. Eject the test image and retire the copied app after use. Archive historical bundles, verify the archive against its source and retain the installer and checksum. Run `python3 Tools/registrations.py` again after manual testing. Resolve paths it flags individually. Never reset machine-wide registration databases.

The scripts verify the Apple silicon architecture, bundled libraries, signatures, read-only mounted image, Finder icon placement, Applications link and a copy of the app. Open the DMG in Finder. Check that the instructions, both icon labels and the platform note fit without scrolling when the tab, path and status bars are visible. Verify the copied app in an isolated account. Check drag to Applications, launch, quit and relaunch. Exercise upgrades using copies of older profiles, local transfers and recovery. Check both appearances, resizing and keyboard access.

Use Xcode 27.3 or newer for published builds with Live Activities. Verify that the application includes `Contents/PlugIns/TideportActivity.appex` and that the host weak-links ActivityKit. Test an active download, privacy changes and dismissal on macOS 27.3 or later. Verify the fallback dashboard on older systems. Toggle Live Activities with background transfers off and a window open. With both enabled, check the native command menu, reopen Transfers, and click a download title to check its selection. Check that the menu count returns after dismissal.

On the test Mac, expand the system card during a synthetic transfer and confirm progress changes. Check that the title opens the correct app and the button controls the intended transfer. Repeat after restarting the Mac or logging back in and after reconnecting external build storage. Record whether the extension actually rendered on each pass. ActivityKit reporting an active session alone cannot establish that.

Check both bundles for App Intents metadata. In an isolated profile, pause and resume one test transfer from the system activity while another stays stopped. Verify VoiceOver labels with privacy on and off, revoke and restore Live Activities permission, then check completion and early dismissal. The ad hoc package uses a Live Activity link to deliver the action to the host and may activate the app. For Developer ID builds, verify direct background intent delivery separately.

For [remote access](docs/remote-viewer.md), verify the listener is initially off. Pair a test browser on loopback and through a private HTTPS proxy with synthetic transfers. Check approval, title privacy, disconnect, revocation, expiry, network holds and a busy port. Verify that a Viewer cannot submit commands. Test promotion and downgrade, single and bulk actions, local stops, stale commands, speed schedules and action history. Inspect the packaged viewer resources and both appearances. Stop test routes after verification.

Default builds are ad hoc signed. Explicitly mark these as unnotarized pre-releases. For stable builds, omit `BETA_NUMBER`, export the Developer ID `SIGN_IDENTITY` for both scripts, and complete notarization and stapling separately. Verify the final ticket, signature, Gatekeeper acceptance and mounted copy. Recompute the checksum after any change to the DMG, including stapling. Keep signing material outside Git.

## Publish and verify

1. Confirm authorization and tag the tested commit. Use a title such as **Tideport v0.7.0-beta.1**. Attach the tested `Tideport-0.7.0-beta.1-macOS-arm64.dmg` and its `.sha256` file. Check the GitHub pre-release flag.
2. Include features to try, macOS and architecture requirements, signature status, upgrade and backup instructions, known limitations and verification results. Distinguish automated checks from hands-on tests.
3. Once published, verify the public tag, update the README download, checksum and notes links together, and run `bash Tools/check-public.sh`. Compare the downloaded installer to the original. Confirm About still reaches [Releases](https://github.com/barrosgusta/tideport/releases).
4. Preserve published tags and downloads. For a regression, warn users, identify the previous compatible build and publish a corrected version. Restore a profile backup before downgrading when compatibility is uncertain.
