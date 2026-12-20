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

    static func open(_ url: URL, reveal: (String) -> Void) {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            guard #available(macOS 27.3, *), supported else { return }
            if let token = DownloadLink.token(url, destination: .show),
                let id = DownloadSession.shared.transferID(for: token)
            {
                reveal(id)
            } else if let token = DownloadLink.token(url) {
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
        private var activityUpdates: Task<Void, Never>?
        private var observedID: String?
        private var hasStarted = false
        private var desired: DownloadSnapshot?
        private var previous: DownloadActivityState?
        private var previousIDs = [String]()
        private var previousWaiting = Set<String>()
        private var nextUpdate = Date.distantPast
        private var dismissed = false
        private var worker: Task<Void, Never>?

        func transferID(for token: String) -> String? {
            guard let library, UserDefaults.standard.bool(forKey: "showLiveDownloads"),
                ActivityAuthorizationInfo().areActivitiesEnabled,
                Activity<DownloadAttributes>.activities.contains(where: {
                    $0.activityState == .active && $0.content.state.rows.contains { $0.token == token }
                })
            else { return nil }
            return controls.transferID(for: token, library: library)
        }

        private func watch(_ id: String) {
            guard observedID != id,
                let activity = Activity<DownloadAttributes>.activities.first(where: { $0.id == id })
            else { return }
            activityUpdates?.cancel()
            observedID = activity.id
            controls.visible = true
            activityUpdates = Task {
                for await state in activity.activityStateUpdates {
                    guard !Task.isCancelled, activity.id == observedID else { return }
                    if state == .dismissed || state == .ended {
                        dismissed = true
                        controls.clear()
                        return
                    }
                }
            }
        }

        func observe(_ library: Library) {
            guard authorization == nil else { return }
            self.library = library
            ControlDownloadIntent.handle = { [weak self] token in
                guard let self, let library = self.library,
                    self.transferID(for: token) != nil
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
                activityUpdates?.cancel()
                activityUpdates = nil
                observedID = nil
                let completed =
                    controls.authorized && UserDefaults.standard.bool(forKey: "showLiveDownloads")
                    && DownloadActivityState.didComplete(previousIDs, in: library)
                let final = ActivityContent<DownloadActivityState>(
                    state: .final(completed: completed), staleDate: nil)
                for item in Activity<DownloadAttributes>.activities {
                    await item.end(
                        final, dismissalPolicy: completed ? .after(.now.addingTimeInterval(4)) : .immediate)
                }
                hasStarted = false
                previous = nil
                previousIDs.removeAll()
                previousWaiting.removeAll()
                nextUpdate = .distantPast
                dismissed = false
                return
            }
            guard !dismissed else { return }
            var activity = Activity<DownloadAttributes>.activities.first
            if let current = activity, current.activityState == .ended || current.activityState == .dismissed
            {
                activity = nil
            }
            if hasStarted && activity == nil {
                dismissed = true
                controls.clear()
                return
            }
            let state = controls.bind(snapshot)
            // Throttle rate updates, but publish privacy, identity and control changes immediately.
            guard
                Date.now >= nextUpdate || previous?.privateMode != state.privateMode
                    || previous?.rows.map(\.name) != state.rows.map(\.name)
                    || previous?.rows.map(\.token) != state.rows.map(\.token)
                    || previousIDs != snapshot.ids || previousWaiting != snapshot.waiting
            else { return }
            let pausedOnly = snapshot.resumable.count == state.count
            let content = ActivityContent(
                state: state, staleDate: pausedOnly ? nil : Date.now.addingTimeInterval(90))
            previous = state
            previousIDs = snapshot.ids
            previousWaiting = snapshot.waiting
            nextUpdate = Date.now.addingTimeInterval(5)
            if let activity {
                hasStarted = true
                watch(activity.id)
                await activity.update(content)
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                do {
                    let created = try Activity.request(attributes: DownloadAttributes(), content: content)
                    hasStarted = true
                    watch(created.id)
                } catch {
                    nextUpdate = Date.now.addingTimeInterval(60)
                }
            }
        }
    }
#endif
