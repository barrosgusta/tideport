// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import TransferCore

// Hashes stay in the host. Only the two displayed rows receive buttons.
struct DownloadSnapshot: Equatable {
    let ids: [String]
    private(set) var resumable = Set<String>()
    private(set) var waiting = Set<String>()
    let state: DownloadActivityState

    static func canPause(_ item: Torrent, retained: Set<String>) -> Bool {
        guard !item.stopped && !item.complete && !item.failed else { return false }
        switch item.state {
        case "downloading", "forcedDL", "stalledDL", "metaDL", "forcedMetaDL":
            return item.dlspeed > 0 || retained.contains(item.id)
        default: return false
        }
    }

    @MainActor init?(library: Library, hideNames: Bool, paused: Set<String> = [], retaining: Set<String> = [])
    {
        guard library.ready, !library.shuttingDown, !library.network.blocked else { return nil }
        var ids = [String]()
        var rows = [DownloadActivityState.Row]()
        var size = 0.0
        var done = 0.0
        for item in library.torrents where !item.complete && !item.failed {
            let canResume = paused.contains(item.id) && item.stopped && library.holds[item.id] == nil
            guard library.holds[item.id] == nil, !library.storage.waitingForDrive(item.id),
                canResume || Self.canPause(item, retained: retaining)
            else { continue }
            if canResume { resumable.insert(item.id) } else if item.dlspeed == 0 { waiting.insert(item.id) }
            let progress = min(1, max(0, item.progress))
            let weight = Double(max(1, item.size))
            ids.append(item.id)
            size += weight
            done += weight * progress
            guard rows.count < 2 else { continue }
            let label = hideNames ? "Download \(ids.count)" : Self.shortName(item.name)
            let eta = item.remaining == "—" ? "" : " · \(item.remaining) remaining"
            let detail = waiting.contains(item.id) ? "Waiting for data" : rate(item.dlspeed) + eta
            rows.append(
                .init(
                    name: label, percent: Int(progress * 100),
                    detail: canResume ? "Paused" : detail, paused: canResume))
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
    var visible = false
    private(set) var retained = Set<String>()
    @ObservationIgnored private var deadlines = [String: ContinuousClock.Instant]()
    @ObservationIgnored private var expiry: Task<Void, Never>?
    private let grace: Duration

    init(grace: Duration = .seconds(15)) {
        self.grace = grace
    }
    @ObservationIgnored private var targets = [String: Target]()
    @ObservationIgnored private var pending = Set<String>()
    @ObservationIgnored private var awaitingStop = Set<String>()

    func setAuthorization(_ allowed: Bool) {
        authorized = allowed
        if !allowed { clear() }
    }

    func clear() {
        visible = false
        expiry?.cancel()
        expiry = nil
        deadlines.removeAll()
        if !retained.isEmpty { retained.removeAll() }
        targets.removeAll()
        awaitingStop.removeAll()
        if !paused.isEmpty { paused.removeAll() }
    }

    // Only transfers already seen on the card get a grace period. Expire them
    // even when the engine has no new data to trigger a SwiftUI update.
    private func track(_ snapshot: DownloadSnapshot) {
        let ids = Set(snapshot.ids)
        if ids != retained { retained = ids }
        guard snapshot.waiting != Set(deadlines.keys) else { return }
        deadlines = deadlines.filter { snapshot.waiting.contains($0.key) }
        let end = ContinuousClock.now.advanced(by: grace)
        for id in snapshot.waiting where deadlines[id] == nil { deadlines[id] = end }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        guard let next = deadlines.values.min() else { return }
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            guard let self, !Task.isCancelled else { return }
            let now = ContinuousClock.now
            let expired = deadlines.filter { $0.value <= now }
            for id in expired.keys { deadlines[id] = nil }
            retained.subtract(expired.keys)
            scheduleExpiry()
        }
    }

    func transferID(for token: String, library: Library) -> String? {
        guard authorized, library.ready, !library.shuttingDown, let target = targets[token],
            library.torrents.contains(where: { $0.id == target.id })
        else { return nil }
        return target.id
    }

    func bind(_ snapshot: DownloadSnapshot) -> DownloadActivityState {
        track(snapshot)
        var state = snapshot.state
        var next = [String: Target]()
        for index in state.rows.indices {
            let target = Target(id: snapshot.ids[index], resume: state.rows[index].paused == true)
            let token = targets.first { $0.value == target }?.key ?? UUID().uuidString
            next[token] = target
            state.rows[index].token = token
        }
        targets = next
        // A queued speed update can arrive after perform returns. Keep a card pause
        // through that update until we see the stopped row, or the transfer leaves.
        awaitingStop.formIntersection(snapshot.ids)
        awaitingStop.subtract(snapshot.resumable)
        let remaining = paused.intersection(snapshot.resumable.union(awaitingStop))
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
                : !paused.contains(row.id) && DownloadSnapshot.canPause(row, retained: retained)
        else { throw CancellationError() }

        // Never invert a command on a delayed or duplicate tap.
        pending.insert(row.id)
        defer { pending.remove(row.id) }
        // A concurrent refresh can observe the stop before the engine call returns.
        if !target.resume {
            awaitingStop.insert(row.id)
            paused.insert(row.id)
        }
        do {
            try await library.engine.perform(target.resume ? .start : .stop, ids: [row.id])
        } catch {
            if !target.resume {
                awaitingStop.remove(row.id)
                paused.remove(row.id)
            }
            library.errorMessage = error.localizedDescription
            throw error
        }
        if authorized && targets[token] == target { targets[token] = nil }
        // Keep a paused row eligible until the engine publishes its new state.
        // Clearing it earlier makes SwiftUI dismiss a one-download activity
        // while the peer connection is being re-established.
        await library.refresh(reset: true)
        if target.resume && !library.torrents.contains(where: { $0.id == row.id && $0.stopped }) {
            paused.remove(row.id)
        }
    }
}

extension DownloadActivityState {
    @MainActor static func didComplete(_ ids: [String], in library: Library?) -> Bool {
        guard let library, library.ready, !ids.isEmpty else { return false }
        let completed = Set(library.torrents.lazy.filter(\.complete).map(\.id))
        return completed.isSuperset(of: ids)
    }
}
