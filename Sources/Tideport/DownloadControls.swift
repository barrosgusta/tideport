// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import TransferCore

// Hashes stay in the host. Only the two displayed rows receive buttons.
struct DownloadSnapshot: Equatable {
    let ids: [String]
    private(set) var resumable = Set<String>()
    let state: DownloadActivityState

    @MainActor init?(library: Library, hideNames: Bool, paused: Set<String> = []) {
        guard library.ready, !library.shuttingDown, !library.network.blocked else { return nil }
        var ids = [String]()
        var rows = [DownloadActivityState.Row]()
        var size = 0.0
        var done = 0.0
        for item in library.torrents where !item.complete && !item.failed {
            let canResume = paused.contains(item.id) && item.stopped && library.holds[item.id] == nil
            guard canResume || (item.dlspeed > 0 && MenuActivity.isActive(item, holds: library.holds)),
                !library.storage.waitingForDrive(item.id)
            else { continue }
            if canResume { resumable.insert(item.id) }
            let progress = min(1, max(0, item.progress))
            let weight = Double(max(1, item.size))
            ids.append(item.id)
            size += weight
            done += weight * progress
            guard rows.count < 2 else { continue }
            let label = hideNames ? "Download \(ids.count)" : Self.shortName(item.name)
            let eta = item.remaining == "—" ? "" : " · \(item.remaining) remaining"
            rows.append(
                .init(
                    name: label, percent: Int(progress * 100),
                    detail: canResume ? "Paused" : rate(item.dlspeed) + eta, paused: canResume))
        }
        guard !ids.isEmpty else { return nil }
        self.ids = ids
        state = .init(rows: rows, count: ids.count, percent: Int(100 * done / size), privateMode: hideNames)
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

@MainActor @Observable final class DownloadControls {
    private struct Target: Equatable {
        let id: String
        let resume: Bool
    }
    private(set) var authorized = false
    private(set) var paused = Set<String>()
    @ObservationIgnored private var targets = [String: Target]()
    @ObservationIgnored private var pending = Set<String>()

    func setAuthorization(_ allowed: Bool) {
        authorized = allowed
        if !allowed { clear() }
    }

    func clear() {
        targets.removeAll()
        if !paused.isEmpty { paused.removeAll() }
    }

    func bind(_ snapshot: DownloadSnapshot) -> DownloadActivityState {
        var state = snapshot.state
        var next = [String: Target]()
        for index in state.rows.indices {
            let target = Target(id: snapshot.ids[index], resume: state.rows[index].paused == true)
            let token = targets.first { $0.value == target }?.key ?? UUID().uuidString
            next[token] = target
            state.rows[index].token = token
        }
        targets = next
        let remaining = paused.intersection(snapshot.resumable.union(pending))
        if paused != remaining { paused = remaining }
        return state
    }

    func perform(_ token: String, library: Library) async throws {
        guard authorized, library.ready, !library.shuttingDown, !library.network.blocked,
            let target = targets[token], !pending.contains(target.id),
            let row = library.torrents.first(where: { $0.id == target.id }),
            !row.complete, !row.failed, library.holds[row.id] == nil,
            !library.storage.waitingForDrive(row.id),
            target.resume
                ? row.stopped && paused.contains(row.id)
                : row.dlspeed > 0 && MenuActivity.isActive(row, holds: library.holds)
        else { throw CancellationError() }

        // Never invert a command on a delayed or duplicate tap.
        pending.insert(row.id)
        defer { pending.remove(row.id) }
        do {
            try await library.engine.perform(target.resume ? .start : .stop, ids: [row.id])
        } catch {
            library.errorMessage = error.localizedDescription
            throw error
        }
        if authorized && targets[token] == target {
            targets[token] = nil
            if target.resume { paused.remove(row.id) } else { paused.insert(row.id) }
        }
        await library.refresh(reset: true)
    }
}

extension DownloadActivityState {
    @MainActor static func didComplete(_ ids: [String], in library: Library?) -> Bool {
        guard let library, library.ready, !ids.isEmpty else { return false }
        let completed = Set(library.torrents.lazy.filter(\.complete).map(\.id))
        return completed.isSuperset(of: ids)
    }
}
