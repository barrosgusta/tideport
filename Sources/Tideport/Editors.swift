import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct FolderField: View {
    @Binding var path: String
    var body: some View {
        HStack {
            TextField("Folder", text: $path)
            Button("Choose…") { if let folder = chooseFolder() { path = folder } }
        }
    }
}

struct EditView: View {
    let library: Library
    let editor: Editor
    var onCategory: ((String, String) -> Void)? = nil
    @FocusState private var focusName: Bool
    @State private var value = ""
    @State private var folder = ""
    @State private var failure: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editor.title).font(.title2.bold())
            if case .categoryFolder(let name) = editor {
                Label(name, systemImage: "folder")
            } else {
                TextField(editor.title, text: $value).focused($focusName).onSubmit {
                    if valid && !busy { save() }
                }
            }
            switch editor {
            case .category, .categoryFolder:
                FolderField(path: $folder)
                Text(
                    onCategory == nil
                        ? "For new transfers only. Leave blank to use the default downloads folder."
                        : "Leave blank to keep the current download folder."
                )
                .font(.caption).foregroundStyle(.secondary)
            default: EmptyView()
            }
            if case .peer = editor {
                Text("Enter an IP address and port, for example 192.0.2.1:6881.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if case .tags = editor {
                Text("Comma-separated tags replace the current tags. Leave blank to clear them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(!valid)
            }.disabled(busy)
        }.padding(24).frame(width: 410).onAppear {
            value = editor.value
            focusName = true
            if case .categoryFolder(let name) = editor { folder = library.categoryPaths[name] ?? "" }
        }
    }

    var valid: Bool {
        if case .categoryFolder = editor { return true }
        if case .tags = editor { return true }
        if case .feed = editor { return Addition.accepts(value) && !value.lowercased().hasPrefix("magnet:") }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                switch editor {
                case .rename(let row):
                    try await library.engine.perform(.rename(value), ids: [row.id])
                case .tags(let rows):
                    try await library.engine.perform(.tags(value), ids: rows.map(\.id))
                case .category:
                    let created = try await library.engine.category(value, folder: folder)
                    await library.refresh()
                    onCategory?(created, folder)
                    dismiss()
                    return
                case .categoryFolder(let name):
                    try await library.engine.category(name, folder: folder, editing: true)
                case .limits, .schedule, .rule: return
                case .tracker(let row):
                    try await library.engine.perform(.tracker(value), ids: [row.id])
                case .peer(let row):
                    try await library.engine.perform(.peer(value), ids: [row.id])
                case .feed:
                    try await library.engine.feed(.subscribe, url: value)
                    Task { _ = await library.engine.subscriptions() }
                }
                await library.refresh()
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}

struct RemovalView: View {
    let library: Library
    let rows: [Torrent]
    @State private var deleteFiles = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Remove \(rows.count == 1 ? "Torrent" : "\(rows.count) Torrents")?", systemImage: "trash")
                .font(.title2.bold())
            Text(rows.prefix(3).map(\.name).joined(separator: "\n")).lineLimit(3).truncationMode(.middle)
            Toggle("Also delete downloaded files", isOn: $deleteFiles)
            Text(
                deleteFiles
                    ? "Downloaded files will be deleted. This can’t be undone."
                    : "Downloaded files will stay on disk."
            )
            .foregroundStyle(deleteFiles ? Color.red : Color.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(deleteFiles ? "Remove and Delete Files" : "Remove", role: .destructive) {
                    library.act(.remove(deleteFiles: deleteFiles), on: rows)
                    dismiss()
                }
            }
        }.padding(24).frame(width: 420)
    }
}
