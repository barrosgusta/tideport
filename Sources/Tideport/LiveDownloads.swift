// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import TransferCore

extension DownloadActivityState {
    @MainActor init?(library: Library, hideNames: Bool) {
        guard library.ready, !library.shuttingDown, !library.network.blocked else { return nil }
        var count = 0
        var rows = [Row]()
        var size = 0.0
        var done = 0.0
        for item in library.torrents
        where !item.complete && item.dlspeed > 0
            && MenuActivity.isActive(item, holds: library.holds)
        {
            let progress = min(1, max(0, item.progress))
            let weight = Double(max(1, item.size))
            count += 1
            size += weight
            done += weight * progress
            guard rows.count < 2 else { continue }
            let label = hideNames ? "Download \(count)" : Self.shortName(item.name)
            let eta = item.remaining == "—" ? "" : " · \(item.remaining) remaining"
            rows.append(Row(name: label, percent: Int(progress * 100), detail: rate(item.dlspeed) + eta))
        }
        guard count > 0 else { return nil }
        self.init(rows: rows, count: count, percent: Int(100 * done / size), privateMode: hideNames)
    }

    private static func shortName(_ name: String) -> String {
        var result = ""
        for character in name {
            guard result.utf8.count + character.utf8.count <= 96 else { return result + "…" }
            result.append(character.isNewline ? " " : character)
        }
        return result
    }
}

@MainActor enum LiveDownloads {
    static let supported: Bool = {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            if #available(macOS 27.3, *), let folder = Bundle.main.builtInPlugInsURL {
                return FileManager.default.fileExists(
                    atPath: folder.appending(path: "TideportActivity.appex").path)
            }
        #endif
        return false
    }()

    static func submit(_ state: DownloadActivityState?) {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            if #available(macOS 27.3, *), supported { DownloadSession.shared.submit(state) }
        #endif
    }

    static func stop() async {
        #if canImport(ActivityKit) && compiler(>=6.4.3)
            if #available(macOS 27.3, *), supported {
                let session = DownloadSession.shared
                guard session.hasWork else { return }
                session.submit(nil)
                await session.worker?.value
            }
        #endif
    }
}

#if canImport(ActivityKit) && compiler(>=6.4.3)
    import ActivityKit

    @available(macOS 27.3, *)
    @MainActor private final class DownloadSession {
        static let shared = DownloadSession()
        private var hasStarted = false
        private var desired: DownloadActivityState?
        private var previous: DownloadActivityState?
        private var nextUpdate = Date.distantPast
        private var dismissed = false
        private(set) var worker: Task<Void, Never>?
        var hasWork: Bool { hasStarted || worker != nil }

        func submit(_ state: DownloadActivityState?) {
            desired = state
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

        private func reconcile(_ state: DownloadActivityState?) async {
            guard let state else {
                // Also clear a leftover activity after an interrupted previous run.
                for item in Activity<DownloadAttributes>.activities {
                    await item.end(nil, dismissalPolicy: .immediate)
                }
                hasStarted = false
                previous = nil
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
            // Rates can change every second. Changes to privacy and the list of
            // downloads must reach the system immediately.
            guard
                Date.now >= nextUpdate || previous?.privateMode != state.privateMode
                    || previous?.rows.map(\.name) != state.rows.map(\.name)
            else { return }
            let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(90))
            previous = state
            nextUpdate = Date.now.addingTimeInterval(5)
            if let activity {
                hasStarted = true
                await activity.update(content)
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                do {
                    _ = try Activity.request(attributes: DownloadAttributes(), content: content)
                    hasStarted = true
                } catch {
                    // Authorization or system limits can prevent presentation.
                    // The persistent menu remains usable in either case.
                    nextUpdate = Date.now.addingTimeInterval(60)
                }
            }
        }
    }
#endif
