// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import TransferCore

/// Only poll while the sheet or storage row is active. A path change or a
/// return from Finder starts a new task and cancels the previous reading.
struct WatchStorage: ViewModifier {
    let paths: [String]
    @Binding var readings: [String: Destination]
    var paused = false
    var interval: Duration = .seconds(3)
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let activePaths = paused || phase != .active ? [] : paths
        content.task(id: activePaths) {
            guard !activePaths.isEmpty else { return }
            // Debounce edits without blanking the last reading on every refresh.
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            await Self.observe(activePaths, interval: interval) { result in
                if readings != result { readings = result }
            }
        }
    }

    @MainActor static func observe(
        _ paths: [String], interval: Duration,
        update: ([String: Destination]) -> Void
    ) async {
        while !Task.isCancelled {
            let result = await Destination.readings(for: paths)
            guard !Task.isCancelled else { return }
            update(result)
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }
}
