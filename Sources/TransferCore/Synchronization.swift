// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import TorrentBridge

package struct LibrarySnapshot: Sendable {
    package let automation: Automation
    package let events: [AutomationEvent]
    package let completions: [CompletionEvent]
    package let feedURLs: [String]
    package let rows: [Torrent]?
    package let categoryPaths: [String: String]
    package var categories: [String] { categoryPaths.keys.sorted() }
    package let stats: TransferStats
    package let network: NetworkStatus
    package let alternate, fullUpdate: Bool
    package let recovery: [RecoveryIssue]
    package let restoredIndex: Bool
    package let holds: [String: String]
    package let lowSpace: Set<String>
}

struct SyncState {
    var rows = [String: Torrent]()
    var remoteTargets = [String: RemoteTarget]()
    var reset = true
    var waitingForMove = Set<String>()
    var moving = [String: String]()
    var finished = [String: Date]()
    var lastUpload = [String: Date]()
    var nextSave = ContinuousClock.now.advanced(by: .seconds(30))

    mutating func forget(_ id: String) {
        rows[id] = nil
        remoteTargets[id] = nil
        waitingForMove.remove(id)
        moving[id] = nil
        finished[id] = nil
        lastUpload[id] = nil
    }
}

extension Engine {
    private func makeRow(_ s: TPStatus, _ item: Record) -> Torrent {
        let limits = item.limits
        let base = max(s.downloaded, s.progress >= 1 ? s.size : 0)
        let content = URL(fileURLWithPath: s.path).appending(path: s.name)
        let moving = state.moving[s.identifier] != nil && s.problem.isEmpty
        let waiting =
            binding.status.blocked && item.manuallyStopped != true && item.automaticHold == nil
            && s.problem.isEmpty && !s.state.hasPrefix("stopped")
        let eta =
            !waiting && s.downRate > 0 ? Int64(Double(s.size) * (1 - s.progress) / Double(s.downRate)) : 0
        let target = state.remoteTargets[s.identifier] ?? RemoteTarget(id: s.identifier, paused: false)
        state.remoteTargets[s.identifier] = target
        return Torrent(
            hash: s.identifier,
            name: item.name.isEmpty ? (s.name.isEmpty ? s.identifier : s.name) : item.name,
            state: moving ? "moving" : (waiting ? "networkHold" : s.state), category: item.category,
            tags: item.tags,
            savePath: item.destination,
            contentPath: content.path, magnetUri: item.magnet, error: s.problem,
            size: s.size, dlspeed: waiting ? 0 : s.downRate, upspeed: waiting ? 0 : s.upRate,
            uploaded: s.uploaded,
            downloaded: s.downloaded,
            addedOn: s.added, eta: eta, numSeeds: Int(s.seeds), numLeechs: Int(s.leeches),
            priority: Int(s.position),
            progress: s.progress, ratio: Double(s.uploaded) / Double(max(1, base)), forceStart: item.forced,
            seqDl: s.sequential,
            fLPiecePrio: item.firstLast, hasMetadata: s.metadata, downloadPath: item.temporary,
            ratioLimit: limits["ratioLimit"].flatMap(Double.init),
            seedingTimeLimit: limits["seedingTimeLimit"].flatMap(Int.init),
            inactiveSeedingTimeLimit: limits["inactiveSeedingTimeLimit"].flatMap(Int.init),
            shareLimitsMode: limits["shareLimitsMode"], shareLimitAction: limits["shareLimitAction"],
            remoteTarget: target, origin: item.origin, originLocation: item.originLocation,
            lastActive: s.lastActive,
            completedOn: s.completed > 0 ? s.completed : nil,
            fileTypes: item.fileTypes, schedule: item.schedule, ruleNotification: item.completion?.notify)
    }

    func shouldStop(_ row: Torrent, now: Date) -> Bool {
        guard row.status == "Seeding", row.shareLimitAction == "Stop" else { return false }
        var matches = [Bool]()
        if let limit = row.ratioLimit, limit > 0 { matches.append(row.ratio >= limit) }
        if let limit = row.seedingTimeLimit, limit > 0 {
            matches.append(now.timeIntervalSince(state.finished[row.id] ?? now) / 60 >= Double(limit))
        }
        if let limit = row.inactiveSeedingTimeLimit, limit > 0 {
            matches.append(now.timeIntervalSince(state.lastUpload[row.id] ?? now) / 60 >= Double(limit))
        }
        return !matches.isEmpty
            && (row.shareLimitsMode == "MatchAll" ? !matches.contains(false) : matches.contains(true))
    }

    package func synchronize(reset: Bool = false) throws -> LibrarySnapshot {
        try checkNetwork()
        let client = try session
        try applySchedule(at: .now)
        let full = reset || state.reset
        var changed = full
        state.reset = false
        for s in try client.changes(full) {
            let id = s.identifier
            guard var item = profile.transfers[id] else { continue }
            // Cache file types once for old profiles and magnets that just acquired metadata.
            if s.metadata, item.fileTypes == nil, let files = try? client.files(id), !files.isEmpty {
                item.fileTypes = RuleInput.types(files.map(\.path))
                profile.transfers[id] = item
            }
            // Commit a move only after libtorrent confirms the new save path.
            if !s.problem.isEmpty {
                if let target = state.moving[id], item.completion?.folder == target {
                    recordEvent(s.name, s.problem, .failed)
                    item.completion = nil
                    profile.transfers[id] = item
                    try persist()
                }
                state.moving[id] = nil
            } else if let target = state.moving[id] {
                if s.path == target {
                    state.moving[id] = nil
                    item.destination = target
                    item.temporary = nil
                    item.volumeIDs = DriveIdentity.capture(item.paths)
                    profile.transfers[id] = item
                    try persist()
                    try client.checkpoint(false)
                }
            } else if s.progress >= 1, item.temporary != nil, s.path == item.destination {
                item.temporary = nil
                item.volumeIDs = DriveIdentity.capture(item.paths)
                profile.transfers[id] = item
                try persist()
            } else if s.progress >= 1, item.temporary != nil, s.path != item.destination {
                try client.perform(.move, key: id, value: item.destination, index: 0)
                state.moving[id] = item.destination
            } else if item.temporary == nil, !s.path.isEmpty, s.path != item.destination {
                // A previous shutdown may have completed a pending move.
                item.destination = s.path
                profile.transfers[id] = item
                try persist()
            }
            let row = makeRow(s, item)
            state.finished[id] = Date.now.addingTimeInterval(-Double(s.finishedSeconds))
            if row.status != "Seeding" || state.lastUpload[id] == nil
                || row.uploaded > (state.rows[id]?.uploaded ?? 0)
            {
                state.lastUpload[id] = .now
            }
            if state.rows[id] != row {
                state.rows[id] = row
                changed = true
            }
        }
        for message in client.takeMessages() { log(message, warning: true) }
        if full || ContinuousClock.now >= policy.nextCheck {
            try protectStorage()
            policy.nextCheck = .now.advanced(by: .seconds(3))
        }
        if ContinuousClock.now >= state.nextSave {
            do { try client.checkpoint(false) } catch { log(error.localizedDescription, warning: true) }
            state.nextSave = .now.advanced(by: .seconds(30))
        }
        var down: Int64 = 0
        var up: Int64 = 0
        var received: Int64 = 0
        var sent: Int64 = 0
        let now = Date.now
        var stop = [String]()
        for row in state.rows.values {
            down += row.dlspeed
            up += row.upspeed
            received += row.downloaded
            sent += row.uploaded
            if !binding.status.blocked, shouldStop(row, now: now) { stop.append(row.id) }
        }
        if !stop.isEmpty { try perform(.stop, ids: stop) }
        let blocked = binding.status.blocked
        let stats = TransferStats(
            dlInfoSpeed: blocked ? 0 : down, upInfoSpeed: blocked ? 0 : up, dlInfoData: received,
            upInfoData: sent,
            connectionStatus: blocked ? "Paused" : (client.port > 0 ? "Listening" : "Offline"),
            dhtNodes: blocked ? 0 : client.nodes)
        let completions = try completeActions()
        return LibrarySnapshot(
            automation: automation, events: profile.events ?? [], completions: completions,
            feedURLs: profile.subscriptions.keys.sorted(),
            rows: changed ? Array(state.rows.values) : nil, categoryPaths: profile.categories,
            stats: stats, network: binding.status, alternate: profile.alternate, fullUpdate: full,
            recovery: recovery.values.sorted { $0.id < $1.id }, restoredIndex: restoredIndex,
            holds: profile.transfers.compactMapValues(\.automaticHold), lowSpace: policy.notices)
    }

    package func files(_ id: String) throws -> [TorrentFile] {
        try session.files(id).map { file in
            TorrentFile(
                index: Int(file.index), priority: Int(file.priority), name: file.path, size: file.size,
                progress: file.size == 0 ? 1 : Double(file.completed) / Double(file.size))
        }
    }
    package func trackers(_ id: String) throws -> [Tracker] {
        try session.trackers(id).compactMap { t in
            guard let url = t["url"] as? String else { return nil }
            return Tracker(
                url: url, msg: t["msg"] as? String ?? "", status: t["status"] as? Int ?? 1,
                numPeers: t["numPeers"] as? Int ?? 0, numSeeds: t["numSeeds"] as? Int ?? 0)
        }
    }
    package func peers(_ id: String) throws -> [String: Peer] {
        var peers = [String: Peer]()
        for p in try session.peers(id) {
            guard let key = p["address"] as? String else { continue }
            peers[key] = Peer(
                client: p["client"] as? String ?? "",
                progress: (p["progress"] as? NSNumber)?.doubleValue ?? 0,
                dlSpeed: p["dlSpeed"] as? Int64 ?? 0, upSpeed: p["upSpeed"] as? Int64 ?? 0, country: nil)
        }
        return peers
    }
    package func pieces(_ id: String) throws -> ([Int], [Int]) {
        let data = try session.pieces(id)
        return (data[0].map(\.intValue), data[1].map(\.intValue))
    }
    @concurrent package static func create(
        source: URL, format: String, trackers: [String], comment: String,
        isPrivate: Bool, progress: @escaping @Sendable (Int) -> Void
    ) async throws -> Data {
        try Task.checkCancellation()
        return try TPSource.createFile(
            source.path, format: format, trackers: trackers, comment: comment,
            privateTorrent: isPrivate
        ) { percent in
            progress(Int(percent))
            return !Task.isCancelled
        }
    }
}
