import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct StorageSettings: View {
    let library: Library
    @Binding var draft: Preferences
    @State private var adding = false

    private var destinations: [String] {
        var folders = Set(library.torrents.flatMap(VolumeRecovery.paths))
        folders.formUnion(library.categoryPaths.values.filter { $0.hasPrefix("/") })
        folders.insert(draft.savePath)
        if draft.tempPathEnabled { folders.insert(draft.tempPath) }
        return folders.filter { !$0.isEmpty }.sorted()
    }

    var body: some View {
        let storage = library.storage
        Form {
            Section {
                Toggle("Keep incomplete downloads in a separate folder", isOn: $draft.tempPathEnabled)
                if draft.tempPathEnabled { FolderField(path: $draft.tempPath) }
            } footer: {
                Text(
                    "Completed files move to their final destination. Changing the temporary folder can move incomplete data."
                )
            }
            Section {
                ForEach(storage.folders) { folder in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(folder.path).lineLimit(1).truncationMode(.middle).help(folder.path)
                            let category = folder.category.isEmpty ? "Uncategorized" : folder.category
                            Text("\(category) · \(folder.start ? "Start automatically" : "Add stopped")")
                                .font(.caption).foregroundStyle(.secondary)
                            if let issue = storage.issues[folder.id] {
                                Text(issue).font(.caption).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        Button("Stop Watching", systemImage: "minus.circle") {
                            storage.remove(folder)
                        }.labelStyle(.iconOnly).buttonStyle(.plain).help("Stop watching this folder")
                    }
                }
                HStack {
                    Button("Watch Folder…", systemImage: "plus") { adding = true }
                    Spacer()
                    Button("Scan Now", systemImage: "arrow.clockwise") {
                        Task { await library.scanFolders() }
                    }.disabled(
                        library.automation.paused || storage.folders.isEmpty || library.scanning
                            || library.addition != nil
                            || library.batch != nil)
                }
            } header: {
                Text("Watched Folders")
            } footer: {
                Text(
                    "Use Automation to add rules for each folder or pause scanning. Original .torrent files stay in place."
                )
            }
            Section {
                Picker("Keep free", selection: $draft.options.reserveMiB) {
                    Text("256 MiB").tag(256)
                    Text("512 MiB").tag(512)
                    Text("1 GiB").tag(1024)
                    Text("2 GiB").tag(2048)
                    Text("5 GiB").tag(5120)
                }
            } header: {
                Text("Low Disk Space")
            } footer: {
                Text(
                    "Warns as space runs low. Downloads pause near the reserve and resume when space is available again."
                )
            }
            Section("Download Destinations") {
                if storage.waiting > 0 {
                    Label(
                        "\(storage.waiting) transfers waiting for a drive",
                        systemImage: "externaldrive.badge.exclamationmark")
                }
                ForEach(destinations, id: \.self) { path in
                    DestinationRow(path: path).id(Key(path: path, volumes: storage.volumes))
                }
            }
            if let failure = storage.failure { Text(failure).foregroundStyle(.red) }
        }
        .sheet(isPresented: $adding) { WatchFolderView(library: library) }
    }

    private struct Key: Hashable {
        let path: String
        let volumes: [String: String]
    }
}

private struct DestinationRow: View {
    let path: String
    @State private var readings = [String: Destination]()
    private var info: Destination? { readings[path] }

    var body: some View {
        HStack {
            Label(path, systemImage: path.hasPrefix("/Volumes/") ? "externaldrive" : "folder")
                .lineLimit(1).truncationMode(.middle).help(path)
            Spacer()
            if let error = info?.problem {
                Text("Unavailable").foregroundStyle(.orange).help(error)
            } else if let size = info?.available {
                Text("\(bytes(size)) free").foregroundStyle(.secondary)
            }
        }.modifier(WatchStorage(paths: [path], readings: $readings, interval: .seconds(10)))
    }
}

private struct WatchFolderView: View {
    let library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var category = ""
    @State private var start = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Watch Folder", systemImage: "folder.badge.plus").font(.title2.bold())
            Text(
                "Import existing and new .torrent files from this folder. Subfolders and symbolic links are ignored."
            )
            .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            FolderField(path: $path)
            Picker("Category", selection: $category) {
                Text("Uncategorized").tag("")
                ForEach(library.categories, id: \.self) { Text($0).tag($0) }
            }
            Toggle("Start automatically", isOn: $start)
            Text("Use a trusted folder. Starting a transfer can upload data to peers.")
                .font(.caption).foregroundStyle(.secondary)
            if let failure { Text(failure).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Watch") {
                    do {
                        let url = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
                        let info = try url.resourceValues(forKeys: [
                            .volumeUUIDStringKey, .isDirectoryKey, .isReadableKey,
                        ])
                        guard info.isDirectory == true && info.isReadable == true else {
                            throw EngineFailure.rejected("Choose a readable folder.")
                        }
                        guard !library.storage.folders.contains(where: { $0.path == url.path }) else {
                            throw EngineFailure.rejected("This folder is already watched.")
                        }
                        library.storage.add(
                            WatchFolder(
                                path: url.path, category: category, start: start,
                                volumeID: info.volumeUUIDString))
                        Task { await library.scanFolders() }
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(!path.hasPrefix("/") || path == "/")
            }
        }.padding(24).frame(width: 460)
    }
}
