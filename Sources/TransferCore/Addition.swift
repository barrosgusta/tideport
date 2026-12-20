// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

package struct Addition: Identifiable {
    package let id = UUID()
    package var file: URL?
    package var source = ""
    package var destination: String
    package let temporaryFolder: String?
    package var start: Bool
    package var name = ""
    package var category = ""
    package var tags = ""
    package var sequential = false
    package var metadata: Metadata?
    package var origin: ImportSource?
    package var originLocation = ""
    package var articleTitle: String?
    package var priority: QueuePlacement = .normal
    package var schedule = SpeedSchedule()
    package var completion = CompletionPlan()
    package var appliedRules = [String]()
    var rssTicket: UUID?
    package var skipped: Set<Int> = []

    package init(preferences: Preferences, url: URL? = nil) {
        destination = preferences.savePath
        temporaryFolder = preferences.tempPathEnabled ? preferences.tempPath : nil
        start = !preferences.addStoppedEnabled
        if let url, url.isFileURL { file = url } else { source = url?.absoluteString ?? "" }
    }

    package mutating func chooseCategory(_ name: String, paths: [String: String], defaultFolder: String) {
        category = name
        let path = paths[name] ?? ""
        if path.isEmpty {
            destination = defaultFolder
        } else if path.hasPrefix("/") {
            destination = path
        } else {
            destination = URL(fileURLWithPath: defaultFolder).appending(path: path).standardizedFileURL.path
        }
    }

    package mutating func useNewCategory(_ name: String, folder: String) {
        category = name
        if !folder.isEmpty { destination = folder }
    }

    package var storagePaths: [String] {
        [destination, temporaryFolder, completion.folder.isEmpty ? nil : completion.folder].compactMap { $0 }
    }

    // The sheet and final admission check must agree, including temporary and completion folders.
    package func storageProblem(in readings: [String: Destination]) -> String? {
        let required = selectedSize
        for path in storagePaths {
            guard let check = readings[path] else { return "Checking storage…" }
            if let problem = check.problem { return "\(problem) (\(path))" }
            guard let required else { continue }
            guard let available = check.available else { return "Cannot read free space in \(path)." }
            if required > available {
                return
                    "\(bytes(required - available)) more needed in \(path). Choose another folder or select fewer files."
            }
        }
        return nil
    }

    package func checkStorage() async throws {
        let readings = await Destination.readings(for: storagePaths)
        if let problem = storageProblem(in: readings) {
            throw EngineFailure.rejected(problem)
        }
    }

    package static func accepts(_ text: String) -> Bool {
        guard !text.contains(where: { $0.isNewline }),
            let url = URLComponents(string: text), let scheme = url.scheme?.lowercased()
        else { return false }
        if scheme == "magnet" {
            return url.queryItems?.contains {
                guard $0.name.lowercased() == "xt", let value = $0.value?.lowercased() else { return false }
                if value.hasPrefix("urn:btih:") {
                    let hash = value.dropFirst("urn:btih:".count)
                    if hash.count == 32 {
                        return hash.allSatisfy { ("a"..."z").contains($0) || ("2"..."7").contains($0) }
                    }
                    return hash.count == 40 && hash.allSatisfy(\.isHexDigit)
                }
                if value.hasPrefix("urn:btmh:1220") {
                    let hash = value.dropFirst("urn:btmh:1220".count)
                    return hash.count == 64 && hash.allSatisfy(\.isHexDigit)
                }
                return false
            } == true
        }
        return ["https", "http"].contains(scheme) && url.host?.isEmpty == false
    }

    package var valid: Bool {
        guard destination.hasPrefix("/") else { return false }
        if file == nil && !Self.accepts(link) { return false }
        guard let metadata else { return file == nil }
        return skipped.count < metadata.info.files.count
    }

    package var link: String { source.trimmingCharacters(in: .whitespacesAndNewlines) }

    package var selectedSize: Int64? {
        guard let metadata else { return nil }
        return skipped.reduce(metadata.info.length) { size, index in
            size - metadata.info.files[index].length
        }
    }

    package func duplicate(in rows: [Torrent]) -> Torrent? {
        if let hash = metadata?.hash, let existing = rows.first(where: { $0.hash == hash }) {
            return existing
        }
        guard link.lowercased().hasPrefix("magnet:") else { return nil }
        func identifiers(_ magnet: String) -> Set<String> {
            let items = URLComponents(string: magnet)?.queryItems ?? []
            return Set(items.compactMap { $0.name.lowercased() == "xt" ? $0.value?.lowercased() : nil })
        }
        let keys = identifiers(link)
        guard !keys.isEmpty else { return nil }
        return rows.first { row in
            let uri = row.magnetUri.lowercased()
            return keys.contains(where: uri.contains) && !keys.isDisjoint(with: identifiers(uri))
        }
    }

}
