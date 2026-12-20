// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import TorrentBridge

package struct RecoveryIssue: Identifiable, Equatable, Sendable {
    package let id, name, destination, problem: String
    package let waitingForDrive, hasBackup, validKey: Bool
}

enum LibraryFiles {
    static func preserve(_ url: URL, root: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let damaged = root.appending(path: "Damaged")
        try fm.createDirectory(at: damaged, withIntermediateDirectories: true)
        try fm.copyItem(at: url, to: damaged.appending(path: UUID().uuidString + "-" + url.lastPathComponent))
    }

    static func load(_ root: URL) throws -> (profile: Profile, fromBackup: Bool) {
        let file = root.appending(path: "Library.json")
        let backup = root.appending(path: "Library.backup.json")
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) || fm.fileExists(atPath: backup.path) else {
            return (Profile(), false)
        }
        func read(_ url: URL) throws -> Profile {
            try JSONDecoder().decode(Profile.self, from: Data(contentsOf: url))
        }
        do { return (try read(file), false) } catch {
            guard let recovered = try? read(backup) else {
                throw EngineFailure.rejected(
                    "The library and its backup are unreadable. Both have been preserved.")
            }
            try preserve(file, root: root)
            return (recovered, true)
        }
    }
}

struct DriveIdentity {
    static func volume(_ path: String) -> String? {
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard parts.count >= 3, parts[1] == "Volumes" else { return nil }
        return "/Volumes/" + parts[2]
    }
    static func capture(_ paths: Set<String>) -> [String: String] {
        var result = [String: String]()
        for root in Set(paths.compactMap(volume)) {
            let url = URL(fileURLWithPath: root)
            if let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeURLKey]),
                values.volume?.standardizedFileURL.path == root, let uuid = values.volumeUUIDString
            {
                result[root] = uuid
            }
        }
        return result
    }
    static func available(_ item: Record) -> Bool {
        let paths = item.paths
        let current = capture(paths)
        for path in paths {
            if let root = volume(path) {
                if let expected = item.volumeIDs?[root] {
                    guard current[root] == expected else { return false }
                } else if !FileManager.default.fileExists(atPath: root) {
                    return false
                }
            }
        }
        return true
    }
}

extension Record {
    var paths: Set<String> { Set([temporary, destination].compactMap { $0 }) }
}

extension Engine {
    func restoreOne(_ key: String, backup: Bool = false) {
        guard var item = profile.transfers[key], let directory else { return }
        let valid = [40, 64].contains(key.count) && key.allSatisfy(\.isHexDigit)
        let available = DriveIdentity.available(item)
        let file = directory.appending(path: "Resume").appending(
            path: (valid ? key : "invalid") + ".fastresume")
        let copy = file.appendingPathExtension("backup")
        do {
            guard valid else { throw EngineFailure.rejected("Invalid transfer identifier.") }
            guard available else {
                throw EngineFailure.rejected("Reconnect the original drive to restore this transfer.")
            }
            let data = try Data(contentsOf: backup ? copy : file)
            if backup { try LibraryFiles.preserve(file, root: directory) }
            let reason = reasonToPause(item)
            let stopped = item.manuallyStopped == true || backup
            let wasRunning = try session.restore(
                key, data: data, directory: item.temporary ?? item.destination,
                paused: stopped || reason != nil, repair: backup
            ).boolValue
            if item.volumeIDs == nil { item.volumeIDs = DriveIdentity.capture(item.paths) }
            if backup {
                item.automaticHold = nil
                item.forced = false
                item.manuallyStopped = true
            } else if !stopped && wasRunning {
                item.automaticHold = reason
            }
            profile.transfers[key] = item
            recovery[key] = nil
            state.reset = true
            policy.nextCheck = .now
        } catch {
            let name =
                item.name.isEmpty
                ? URLComponents(string: item.magnet)?.queryItems?.first(where: { $0.name == "dn" })?.value
                : item.name
            recovery[key] = RecoveryIssue(
                id: key, name: name ?? key, destination: item.destination,
                problem: error.localizedDescription, waitingForDrive: !available,
                hasBackup: valid && FileManager.default.fileExists(atPath: copy.path), validKey: valid)
            log("Couldn’t restore \(key). \(error.localizedDescription)", warning: true)
        }
    }

    package func retryRecovery(_ key: String, backup: Bool = false) throws {
        guard recovery[key] != nil else { return }
        restoreOne(key, backup: backup)
        if let problem = recovery[key] { throw EngineFailure.rejected(problem.problem) }
        try persist()
    }

    package func restoreMounted() throws {
        let pending = recovery.values.filter { $0.waitingForDrive }
        guard !pending.isEmpty else { return }
        for issue in pending { restoreOne(issue.id) }
        try persist()
    }

    package func repair(_ key: String, from file: URL) throws {
        guard let directory, var item = profile.transfers[key], let issue = recovery[key],
            issue.validKey, !issue.waitingForDrive, DriveIdentity.available(item)
        else {
            throw EngineFailure.rejected("The transfer is unavailable.")
        }
        let source = try TPSource.parse(Data(contentsOf: file))
        guard source.identifier == key else {
            throw EngineFailure.rejected("Choose the original torrent for this transfer.")
        }
        let url = directory.appending(path: "Resume/\(key).fastresume")
        try LibraryFiles.preserve(url, root: directory)
        try LibraryFiles.preserve(url.appendingPathExtension("backup"), root: directory)
        try session.add(
            source, directory: item.temporary ?? item.destination, skipped: IndexSet(), stopped: true,
            sequential: false)
        item.automaticHold = nil
        item.manuallyStopped = true
        item.forced = false
        item.firstLast = false
        profile.transfers[key] = item
        recovery[key] = nil
        state.reset = true
        try persist()
    }
}
