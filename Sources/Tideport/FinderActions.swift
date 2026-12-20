// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import SwiftUI
import TransferCore

extension Torrent {
    // The path shown in the inspector is relative to the actual storage root,
    // including a separate incomplete folder while the transfer is in progress.
    func localURL(file: TorrentFile? = nil) -> URL? {
        guard state != "moving", hasMetadata, !contentPath.isEmpty else { return nil }
        let content = URL(fileURLWithPath: contentPath)
        let root = content.deletingLastPathComponent()
        return Self.safeFile(root: root, relative: file?.name ?? content.lastPathComponent)
    }

    static func safeFile(root: URL, relative: String) -> URL? {
        guard !relative.isEmpty, !relative.hasPrefix("/"),
            !relative.split(separator: "/").contains("..")
        else { return nil }
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let file = base.appending(path: relative).standardizedFileURL.resolvingSymlinksInPath()
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard file.path.hasPrefix(prefix), FileManager.default.fileExists(atPath: file.path) else {
            return nil
        }
        return file
    }
}

struct FinderActions: View {
    let library: Library
    let item: Torrent
    var file: TorrentFile? = nil
    var finished: Bool {
        if item.state == "moving" || item.failed || item.state.hasPrefix("checking") { return false }
        if let file { return file.priority > 0 && file.progress >= 1 }
        return item.complete
    }

    var body: some View {
        Button("Show in Finder", systemImage: "folder") {
            withFile { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
        }.keyboardShortcut("r", modifiers: [.command, .shift])
        Button("Quick Look", systemImage: "eye") {
            withFile { library.previewURL = $0 }
        }.disabled(!finished)
        Button("Open", systemImage: "arrow.up.forward.app") {
            withFile { url in
                let resources = try? url.resourceValues(forKeys: [
                    .isDirectoryKey, .isPackageKey, .isExecutableKey,
                ])
                guard let resources, resources.isPackage != true,
                    resources.isDirectory == true || resources.isExecutable != true
                else {
                    library.errorMessage = "Review this item in Finder before opening it."
                    return
                }
                if !NSWorkspace.shared.open(url) { library.errorMessage = "No app could open this file." }
            }
        }.disabled(!finished)
    }

    private func withFile(_ action: (URL) -> Void) {
        guard let url = item.localURL(file: file) else {
            library.errorMessage = "This item isn’t available on disk."
            return
        }
        action(url)
    }
}
