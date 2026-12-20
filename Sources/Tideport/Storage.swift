// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import TransferCore

struct WatchFolder: Codable, Identifiable, Equatable {
    var id = UUID()
    let path: String
    let category: String
    let start: Bool
    let volumeID: String?
    var processed = [String: Fingerprint]()

    struct Fingerprint: Codable, Equatable {
        let modified: Date
        let size: Int
    }

    struct Candidate: Identifiable {
        let url: URL
        let stamp: Fingerprint
        var id: String { url.lastPathComponent }
    }

    @concurrent func scan(now: Date = .now) async throws -> [Candidate] {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        if let volumeID,
            try folder.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString != volumeID
        {
            throw EngineFailure.rejected("Waiting for the original watched volume.")
        }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey,
        ]
        let entries = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        return entries.compactMap { url -> Candidate? in
            guard url.pathExtension.lowercased() == "torrent",
                let values = try? url.resourceValues(forKeys: keys),
                values.isRegularFile == true, values.isSymbolicLink == false,
                let size = values.fileSize, size > 0, let modified = values.contentModificationDate,
                now.timeIntervalSince(modified) >= 2
            else { return nil }
            let stamp = Fingerprint(modified: modified, size: size)
            guard processed[url.lastPathComponent] != stamp else { return nil }
            return Candidate(url: url, stamp: stamp)
        }.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
}

// Keep the volume identity as well as the mount point. A different disk can
// appear at exactly the same path while the original drive is disconnected.
struct VolumeRecovery: Codable, Equatable {
    struct Hold: Codable, Equatable {
        let paths: Set<String>
        let volumes: [String: String]
    }
    private(set) var holds = [String: Hold]()

    static func mounted() -> [String: String] {
        var result = [String: String]()
        for url in FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeUUIDStringKey], options: [.skipHiddenVolumes]) ?? []
        {
            guard url.path.hasPrefix("/Volumes/"),
                let id = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
            else { continue }
            result[url.path] = id
        }
        return result
    }

    static func paths(_ row: Torrent) -> Set<String> {
        var paths: Set<String> = [row.savePath]
        if !row.complete, let download = row.downloadPath, !download.isEmpty { paths.insert(download) }
        return paths
    }

    mutating func disconnect(_ root: String, previous: [String: String], rows: [Torrent]) -> [String] {
        guard previous[root] != nil else { return [] }
        var stop = [String]()
        for row in rows where !row.stopped && !row.failed && holds[row.id] == nil {
            let paths = Self.paths(row)
            let volumes = previous.filter { mount, _ in
                paths.contains { $0 == mount || $0.hasPrefix(mount + "/") }
            }
            guard volumes[root] != nil else { continue }
            holds[row.id] = Hold(paths: paths, volumes: volumes)
            stop.append(row.id)
        }
        return stop
    }

    func resumable(rows: [Torrent], mounted: [String: String]) -> [String] {
        rows.compactMap { row in
            guard let hold = holds[row.id], Self.paths(row) == hold.paths,
                hold.volumes.allSatisfy({ mounted[$0.key] == $0.value })
            else { return nil }
            return row.id
        }
    }

    mutating func forget(_ ids: [String]) {
        for id in ids { holds.removeValue(forKey: id) }
    }
}

@MainActor @Observable
final class Storage {
    private struct State: Codable {
        var folders = [WatchFolder]()
        var recovery = VolumeRecovery()
    }
    private var state = State()
    private let file: URL
    private(set) var volumes = VolumeRecovery.mounted()
    var issues = [UUID: String]()
    var failure: String?
    var folders: [WatchFolder] { state.folders }
    var knownDrives: [String: [String: String]] { state.recovery.holds.mapValues(\.volumes) }
    var waiting: Int { state.recovery.holds.count }
    private var readable = true

    init(profile: URL) {
        file = profile.appending(path: "Storage.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
        } catch {
            readable = false
            failure = "Could not load storage settings. The original file was preserved."
        }
    }

    private func save() {
        guard readable else { return }
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
            failure = nil
        } catch { failure = error.localizedDescription }
    }

    func add(_ folder: WatchFolder) {
        guard readable, !folders.contains(where: { $0.path == folder.path }) else { return }
        state.folders.append(folder)
        save()
    }

    func remove(_ folder: WatchFolder) {
        state.folders.removeAll { $0.id == folder.id }
        issues[folder.id] = nil
        save()
    }

    func record(_ candidate: WatchFolder.Candidate, in folder: WatchFolder) {
        guard let index = state.folders.firstIndex(where: { $0.id == folder.id }) else { return }
        state.folders[index].processed[candidate.id] = candidate.stamp
        save()
    }

    func disconnect(_ root: String, rows: [Torrent]) -> [String] {
        let ids = state.recovery.disconnect(root, previous: volumes, rows: rows)
        if !ids.isEmpty { save() }
        return ids
    }

    func refreshMounts(_ current: [String: String]) {
        volumes = current
    }

    func resumable(_ rows: [Torrent]) -> [String] {
        state.recovery.resumable(rows: rows, mounted: volumes)
    }

    func waitingForDrive(_ id: String) -> Bool { state.recovery.holds[id] != nil }

    func forget(_ ids: [String]) {
        guard ids.contains(where: waitingForDrive) else { return }
        state.recovery.forget(ids)
        save()
    }
}
