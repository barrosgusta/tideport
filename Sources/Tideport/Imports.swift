import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct ImportBatch: Identifiable {
    let id = UUID()
    let urls: [URL]
}

extension Library {
    // Both unattended and bulk imports use the same preflight as the Add sheet.
    // Existing transfers keep their category, destination and run state.
    func importFile(_ url: URL, category: String, start: Bool, watchID: UUID? = nil) async throws -> Bool {
        guard ready, let preferences else { throw EngineFailure.stopped }
        guard category.isEmpty || categories.contains(category) else {
            throw EngineFailure.rejected("The selected category no longer exists.")
        }
        let file = try await engine.parse(url)
        do {
            var draft = Addition(preferences: preferences, url: url)
            draft.metadata = file
            draft.chooseCategory(category, paths: categoryPaths, defaultFolder: preferences.savePath)
            draft.start = start
            if let watchID, let watch = storage.folders.first(where: { $0.id == watchID }) {
                draft.origin = .watched
                draft.originLocation = watch.path
            }
            draft = automation.applying(to: draft, paths: categoryPaths, defaultFolder: preferences.savePath)
            if draft.duplicate(in: torrents) != nil {
                await engine.cancelPreview(file)
                return false
            }
            try await draft.checkStorage()
            try Task.checkCancellation()
            if let watchID, automation.paused || !storage.folders.contains(where: { $0.id == watchID }) {
                throw CancellationError()
            }
            guard ready, draft.valid else { throw EngineFailure.rejected("Cannot import this file.") }
            try await engine.add(draft)
            await refresh()
            return true
        } catch {
            await engine.cancelPreview(file)
            throw error
        }
    }

    func scanFolders() async {
        guard ready, !automation.paused, !storage.folders.isEmpty, !scanning, addition == nil, batch == nil
        else { return }
        scanning = true
        defer { scanning = false }
        var added = 0
        for folder in storage.folders {
            var problem: String?
            do {
                let files = try await folder.scan()
                for item in files {
                    guard ready, !automation.paused, !Task.isCancelled, addition == nil, batch == nil,
                        storage.folders.contains(where: { $0.id == folder.id })
                    else { return }
                    do {
                        let imported = try await importFile(
                            item.url, category: folder.category, start: folder.start, watchID: folder.id)
                        if imported { added += 1 }
                        try await engine.importEvent(
                            item.id, detail: imported ? "Imported from watched folder" : "Already in library",
                            result: imported ? .ran : .skipped)
                        storage.record(item, in: folder)
                    } catch is CancellationError { return } catch {
                        try? await engine.importEvent(
                            item.id, detail: error.localizedDescription, result: .failed)
                        problem = "\(item.id) · \(error.localizedDescription)"
                    }
                }
            } catch { problem = error.localizedDescription }
            storage.issues[folder.id] = problem
        }
        if added > 0 { notice = "Imported \(added) from watched folders." }
    }

    func receive(_ urls: [URL]) {
        if urls.count > 1, urls.allSatisfy({ $0.isFileURL && $0.pathExtension.lowercased() == "torrent" }),
            ready, addition == nil, batch == nil, editor == nil, removal.isEmpty, !creator
        {
            batch = ImportBatch(urls: urls)
        } else {
            for url in urls { receive(url) }
        }
    }
}

struct BatchView: View {
    let library: Library
    let batch: ImportBatch
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<Int>
    @State private var category = ""
    @State private var start: Bool
    @State private var completed = [Int: String]()
    @State private var errors = [Int: String]()
    @State private var busy = false

    init(library: Library, batch: ImportBatch) {
        self.library = library
        self.batch = batch
        _selection = State(initialValue: Set(batch.urls.indices))
        _start = State(initialValue: library.preferences?.addStoppedEnabled == false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import Torrents").font(.title2.bold())
            HStack {
                Text("\(selection.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("All") { selection = Set(batch.urls.indices).subtracting(completed.keys) }
                Button("None") { selection = [] }
            }
            List(Array(batch.urls.indices), id: \.self) { index in
                HStack {
                    Toggle(
                        isOn: Binding(
                            get: { selection.contains(index) },
                            set: { on in
                                if on { selection.insert(index) } else { selection.remove(index) }
                            })
                    ) {
                        Text(batch.urls[index].lastPathComponent).lineLimit(1).truncationMode(.middle)
                            .help(batch.urls[index].path)
                    }.disabled(completed[index] != nil)
                    Spacer()
                    if let status = completed[index] { Text(status).foregroundStyle(.secondary) }
                }
                if let error = errors[index] { Text(error).font(.caption).foregroundStyle(.red) }
            }.frame(height: 205).border(.separator)
            HStack {
                Picker("Category", selection: $category) {
                    Text("Uncategorized").tag("")
                    ForEach(library.categories, id: \.self) { Text($0).tag($0) }
                }
                Toggle("Start transfers", isOn: $start)
            }
            if !library.automation.paused && library.automation.actions.contains(where: \.enabled) {
                Text("Matching rules apply after these defaults. Review individually to choose per transfer.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            let custom = library.categoryPaths[category] ?? ""
            Text(custom.isEmpty ? library.preferences?.savePath ?? "" : custom)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Divider()
            HStack {
                Button("Review Individually") {
                    library.pending.insert(
                        contentsOf: selection.sorted().map { (batch.urls[$0], category, start, nil, nil) },
                        at: 0)
                    dismiss()
                }.disabled(selection.isEmpty)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(completed.isEmpty ? "Cancel" : "Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Selected") {
                    busy = true
                    Task {
                        defer { busy = false }
                        for index in selection.sorted() {
                            do {
                                let added = try await library.importFile(
                                    batch.urls[index], category: category, start: start)
                                completed[index] = added ? "Added" : "Already in library"
                                errors[index] = nil
                                selection.remove(index)
                            } catch { errors[index] = error.localizedDescription }
                        }
                    }
                }.keyboardShortcut(.defaultAction).disabled(selection.isEmpty)
            }
        }.disabled(busy).interactiveDismissDisabled(busy).padding(22).frame(width: 555)
    }
}
