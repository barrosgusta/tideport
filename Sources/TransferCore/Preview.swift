// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation

package struct PreviewNode: Identifiable, Sendable {
    package let id: Int
    package let name: String
    package let children: [PreviewNode]?
    package let indices: IndexSet
    package let size: Int64

    package static func tree(_ files: [Metadata.File]) -> [PreviewNode] {
        struct Entry {
            let index: Int
            let parts: [Substring]
        }
        func group(_ entries: [Entry], depth: Int) -> [PreviewNode] {
            let groups = Dictionary(grouping: entries) { $0.parts[depth] }
            var nodes = [PreviewNode]()
            for (name, members) in groups {
                var folders = [Entry]()
                for member in members {
                    if member.parts.count > depth + 1 && depth < 64 {
                        folders.append(member)
                    } else {
                        let index = member.index
                        nodes.append(
                            PreviewNode(
                                id: index, name: member.parts[depth...].joined(separator: "/"),
                                children: nil, indices: IndexSet(integer: index), size: files[index].length))
                    }
                }
                if let first = folders.first {
                    let indices = IndexSet(folders.map(\.index))
                    nodes.append(
                        PreviewNode(
                            id: -(first.index * 65 + depth + 1), name: String(name),
                            children: group(folders, depth: depth + 1), indices: indices,
                            size: indices.reduce(0) { $0 + files[$1].length }))
                }
            }
            return nodes.sorted {
                if ($0.children == nil) != ($1.children == nil) { return $0.children != nil }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        let entries = files.enumerated().map { index, file in
            Entry(index: index, parts: file.path.split(separator: "/", omittingEmptySubsequences: false))
        }
        return group(entries, depth: 0)
    }
}

package struct Destination: Sendable, Equatable {
    package let available: Int64?
    package let problem: String?

    package static func readings(for paths: [String]) async -> [String: Self] {
        var results: [String: Self] = [:]
        for path in paths where results[path] == nil {
            results[path] = await inspect(path)
        }
        return results
    }

    // Look up the containing volume without creating a folder on a missing drive.
    @concurrent package static func inspect(_ path: String) async -> Self {
        guard path.hasPrefix("/") else {
            return Self(available: nil, problem: "Choose an absolute folder path.")
        }
        let manager = FileManager.default
        var url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var directory: ObjCBool = false
        while !manager.fileExists(atPath: url.path, isDirectory: &directory) {
            if url.pathComponents.count <= 1 || url.deletingLastPathComponent().path == "/Volumes" {
                return Self(available: nil, problem: "The destination drive is unavailable.")
            }
            url.deleteLastPathComponent()
        }
        guard directory.boolValue && manager.isWritableFile(atPath: url.path) else {
            return Self(available: nil, problem: "Choose a writable folder.")
        }
        let attributes = try? manager.attributesOfFileSystem(forPath: url.path)
        return Self(available: (attributes?[.systemFreeSize] as? NSNumber)?.int64Value, problem: nil)
    }
}
