// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import TransferCore

@MainActor enum LiveDownloads {
    static let controls = DownloadControls()
    static let supported: Bool = {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            if #available(macOS 27.3, *), let folder = Bundle.main.builtInPlugInsURL {
                return FileManager.default.fileExists(
                    atPath: folder.appending(path: "TideportActivity.appex").path)
            }
        #endif
        return false
    }()

    static func observe(_ library: Library) {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            if #available(macOS 27.3, *), supported { DownloadSession.shared.observe(library) }
        #endif
    }

    static func open(_ url: URL) {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            if #available(macOS 27.3, *), supported, let token = DownloadLink.token(url) {
                Task {
                    // The same validation applies to a button and a link, including
                    // expired controls delivered after an activity has ended.
                    _ = try? await ControlDownloadIntent(token: token).perform()
                }
            }
        #endif
    }

    static func submit(_ snapshot: DownloadSnapshot?) {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            if #available(macOS 27.3, *), supported { DownloadSession.shared.submit(snapshot) }
        #endif
    }

    static func stop() async {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            if #available(macOS 27.3, *), supported {
                await DownloadSession.shared.stop()
            }
        #endif
    }
}

#if canImport(ActivityKit) && compiler(>=6.4.3)
    import ActivityKit

    @available(macOS 27.3, *)
    @MainActor private final class DownloadSession {
        static let shared = DownloadSession()
        private let controls = LiveDownloads.controls
        private weak var library: Library?
        private var authorization: Task<Void, Never>?
        private var hasStarted = false
        private var desired: DownloadSnapshot?
        private var previous: DownloadActivityState?
        private var previousIDs = [String]()
        private var nextUpdate = Date.distantPast
        private var dismissed = false
        private var worker: Task<Void, Never>?

        func observe(_ library: Library) {
            guard authorization == nil else { return }
            self.library = library
            ControlDownloadIntent.handle = { [weak self] token in
                guard let self, let library = self.library,
                    UserDefaults.standard.bool(forKey: "backgroundTransfers"),
                    UserDefaults.standard.bool(forKey: "showLiveDownloads"),
                    ActivityAuthorizationInfo().areActivitiesEnabled,
                    Activity<DownloadAttributes>.activities.contains(where: {
                        $0.activityState == .active && $0.content.state.rows.contains { $0.token == token }
                    })
                else { throw CancellationError() }
                try await self.controls.perform(token, library: library)
                await self.worker?.value
            }
            authorization = Task {
                let info = ActivityAuthorizationInfo()
                controls.setAuthorization(info.areActivitiesEnabled)
                for await allowed in info.activityEnablementUpdates {
                    guard !Task.isCancelled else { return }
                    controls.setAuthorization(allowed)
                    if !allowed { submit(nil) }
                }
            }
        }

        func stop() async {
            authorization?.cancel()
            authorization = nil
            ControlDownloadIntent.handle = nil
            controls.setAuthorization(false)
            submit(nil)
            await worker?.value
        }

        func submit(_ snapshot: DownloadSnapshot?) {
            desired = controls.authorized ? snapshot : nil
            if desired == nil { controls.clear() }
            guard worker == nil else { return }
            worker = Task {
                defer { worker = nil }
                repeat {
                    let value = desired
                    await reconcile(value)
                    if value == desired { break }
                } while true
            }
        }

        private func reconcile(_ snapshot: DownloadSnapshot?) async {
            guard let snapshot else {
                // Only report completion if the entire last batch is known to be done.
                let completed = DownloadActivityState.didComplete(previousIDs, in: library)
                let final = ActivityContent<DownloadActivityState>(
                    state: .final(completed: completed), staleDate: nil)
                for item in Activity<DownloadAttributes>.activities {
                    await item.end(final, dismissalPolicy: .immediate)
                }
                hasStarted = false
                previous = nil
                previousIDs.removeAll()
                nextUpdate = .distantPast
                dismissed = false
                return
            }
            guard !dismissed else { return }
            let activity = Activity<DownloadAttributes>.activities.first
            if hasStarted && activity == nil {
                dismissed = true
                return
            }
            if let activity, activity.activityState == .dismissed || activity.activityState == .ended {
                dismissed = true
                return
            }
            let state = controls.bind(snapshot)
            // Throttle rate updates, but publish privacy, identity and control changes immediately.
            guard
                Date.now >= nextUpdate || previous?.privateMode != state.privateMode
                    || previous?.rows.map(\.name) != state.rows.map(\.name)
                    || previous?.rows.map(\.token) != state.rows.map(\.token)
                    || previousIDs != snapshot.ids
            else { return }
            let pausedOnly = snapshot.resumable.count == state.count
            let content = ActivityContent(
                state: state, staleDate: pausedOnly ? nil : Date.now.addingTimeInterval(90))
            previous = state
            previousIDs = snapshot.ids
            nextUpdate = Date.now.addingTimeInterval(5)
            if let activity {
                hasStarted = true
                await activity.update(content)
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                do {
                    _ = try Activity.request(attributes: DownloadAttributes(), content: content)
                    hasStarted = true
                } catch {
                    nextUpdate = Date.now.addingTimeInterval(60)
                }
            }
        }
    }
#endif
