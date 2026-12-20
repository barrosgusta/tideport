import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct AddView: View {
    let library: Library
    @State var draft: Addition
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var beforeRules: Addition?
    @State private var newCategory = false
    @State private var failure: String?
    @State private var request: String?
    @State private var tree = [PreviewNode]()
    @State private var readings = [String: Destination]()

    private var urlBlocked: Bool {
        library.preferences?.networkInterface != nil && draft.file == nil && draft.metadata == nil
            && Addition.accepts(draft.link) && !draft.link.lowercased().hasPrefix("magnet:")
    }

    private var duplicate: Torrent? { draft.duplicate(in: library.torrents) }
    private var checked: Bool { draft.storagePaths.allSatisfy { readings[$0] != nil } }
    private var storageProblem: String? { checked ? draft.storageProblem(in: readings) : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: draft.file == nil ? "link" : "doc.badge.plus")
                    .font(.title2).foregroundStyle(.tint)
                Text("Add Torrent").font(.title2.bold())
                Spacer()
            }
            if let file = draft.file {
                if draft.metadata == nil {
                    Label(file.lastPathComponent, systemImage: "doc").lineLimit(1).truncationMode(.middle)
                    if failure == nil { ProgressView().controlSize(.small) }
                }
            } else {
                linkEntry
            }
            if let data = draft.metadata {
                PreviewFiles(metadata: data, tree: tree, skipped: $draft.skipped)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Save to")
                    FolderField(path: $draft.destination)
                }
                GridRow {
                    Text("")
                    HStack(spacing: 6) {
                        if let size = draft.selectedSize {
                            Text("\(bytes(size)) selected")
                        } else if draft.file == nil && Addition.accepts(draft.link) {
                            Text("Size unknown")
                        }
                        if let available = readings[draft.destination]?.available {
                            Text("\(bytes(available)) available")
                        }
                    }.font(.caption).foregroundStyle(storageProblem != nil ? Color.red : Color.secondary)
                }
                GridRow {
                    Text("Name")
                    TextField("Original name", text: $draft.name)
                }
                GridRow {
                    Text("Category")
                    Menu {
                        Picker(
                            "Category",
                            selection: Binding(
                                get: { draft.category },
                                set: {
                                    draft.chooseCategory(
                                        $0, paths: library.categoryPaths,
                                        defaultFolder: library.preferences?.savePath ?? draft.destination)
                                }
                            )
                        ) {
                            Text("Uncategorized").tag("")
                            ForEach(library.categories, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.inline).labelsHidden()
                        Divider()
                        Button("New Category…", systemImage: "plus") { newCategory = true }
                    } label: {
                        Text(draft.category.isEmpty ? "Uncategorized" : draft.category).lineLimit(1)
                    }.frame(maxWidth: 240).accessibilityLabel("Category")
                }
                GridRow {
                    Text("Tags")
                    TextField("Comma-separated tags", text: $draft.tags)
                }
            }
            if !draft.appliedRules.isEmpty {
                HStack {
                    Label(draft.appliedRules.joined(separator: ", "), systemImage: "checkmark.circle")
                        .lineLimit(1).help("Rules applied to this draft")
                    Spacer()
                    Button("Undo Rules") {
                        guard let original = beforeRules else { return }
                        draft.destination = original.destination
                        draft.category = original.category
                        draft.tags = original.tags
                        draft.priority = original.priority
                        draft.schedule = original.schedule
                        draft.completion = original.completion
                        draft.appliedRules = []
                        beforeRules = nil
                    }
                }
            } else if draft.metadata != nil || Addition.accepts(draft.link) {
                let matches = library.automation.matching(RuleInput(draft))
                if !matches.isEmpty {
                    HStack {
                        Label(
                            matches.map(\.name).joined(separator: ", "), systemImage: "bolt.horizontal.circle"
                        ).lineLimit(1)
                        Spacer()
                        Button("Apply Rules") {
                            beforeRules = draft
                            draft = library.automation.applying(
                                to: draft, paths: library.categoryPaths,
                                defaultFolder: library.preferences?.savePath ?? draft.destination)
                        }.help(matches.map(\.summary).joined(separator: "\n"))
                    }
                }
            }
            if let temporary = draft.temporaryFolder {
                Label("Incomplete files in \(temporary)", systemImage: "folder.badge.clock").font(.caption)
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 20) {
                Toggle("Start torrent", isOn: $draft.start)
                Toggle("Download sequentially", isOn: $draft.sequential)
            }
            if let duplicate {
                Label("Already in your library · \(duplicate.name)", systemImage: "doc.on.doc")
                    .foregroundStyle(.secondary).lineLimit(2)
            } else if let error = storageProblem ?? failure {
                Text(error).foregroundStyle(.red).textSelection(.enabled).lineLimit(3)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let duplicate {
                    Button("Show Transfer") {
                        reveal(duplicate.id)
                        dismiss()
                    }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Add") { submit() }.keyboardShortcut(.defaultAction)
                        .disabled(
                            urlBlocked || !draft.valid || request != nil || !checked || storageProblem != nil)
                }
            }
        }
        .padding(22).frame(width: 560).disabled(busy).interactiveDismissDisabled(busy)
        .modifier(WatchStorage(paths: draft.storagePaths, readings: $readings, paused: busy))
        .task(id: request) {
            guard draft.metadata == nil && (draft.file != nil || request != nil) else { return }
            await fetchPreview(request)
        }
        .sheet(isPresented: $newCategory) {
            EditView(library: library, editor: .category) { name, folder in
                draft.useNewCategory(name, folder: folder)
            }
        }
        .onDisappear { discardPreview() }
    }

    private var linkEntry: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                TextField("Magnet link or torrent URL", text: $draft.source)
                    .textFieldStyle(.roundedBorder)
                    .disabled(request != nil || draft.metadata != nil || !draft.appliedRules.isEmpty)
                    .onChange(of: draft.source) { failure = nil }
                if request != nil {
                    ProgressView().controlSize(.small)
                    Button("Stop") { request = nil }
                } else if draft.metadata != nil {
                    if draft.appliedRules.isEmpty { Button("Change Link") { discardPreview() } }
                } else {
                    Button("Preview Files") { request = draft.link }
                        .disabled(
                            urlBlocked || library.network.blocked || !Addition.accepts(draft.link)
                                || duplicate != nil)
                }
            }
            if urlBlocked {
                Text(
                    "URL downloads are off while an interface is selected. Open a torrent file or paste a magnet link."
                )
                .font(.caption).foregroundStyle(.secondary)
            } else if library.network.blocked {
                Text(
                    "Transfers are paused. You can add this torrent now and resume on the selected interface later."
                )
                .font(.caption).foregroundStyle(.secondary)
            } else if draft.metadata == nil {
                Text(
                    request != nil
                        ? "Getting file names and sizes…"
                        : "Use Preview Files to check if the download fits. This contacts the source or peers."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func fetchPreview(_ source: String?) async {
        failure = nil
        defer { if !Task.isCancelled { request = nil } }
        do {
            let data: Metadata
            if let file = draft.file {
                data = try await library.engine.parse(file)
            } else if let source {
                data = try await library.engine.preview(source: source)
            } else {
                return
            }
            let nodes = await Task.detached { PreviewNode.tree(data.info.files) }.value
            if Task.isCancelled {
                await library.engine.cancelPreview(data)
                return
            }
            tree = nodes
            draft.metadata = data
            draft.skipped = Set(data.info.files.indices.filter { data.info.files[$0].priority == 0 })
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func discardPreview() {
        guard let data = draft.metadata else { return }
        Task { await library.engine.cancelPreview(data) }
        draft.metadata = nil
        draft.skipped = []
        tree = []
    }

    private func reveal(_ id: String) {
        library.section = .transfers(.all)
        library.query = ""
        library.selection = [id]
    }

    private func submit() {
        busy = true
        Task {
            defer { busy = false }
            do {
                failure = nil
                readings = await Destination.readings(for: draft.storagePaths)
                guard storageProblem == nil, duplicate == nil else { return }
                let id = try await library.engine.add(draft)
                library.pendingSelection = id
                reveal(id)
                await library.refresh()
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct PreviewFiles: View {
    let metadata: Metadata
    let tree: [PreviewNode]
    @Binding var skipped: Set<Int>

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(metadata.info.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(metadata.info.files.count - skipped.count) of \(metadata.info.files.count) files")
                    .font(.caption).foregroundStyle(.secondary)
                Button("All") { skipped.removeAll() }
                Button("None") { skipped = Set(metadata.info.files.indices) }
            }.controlSize(.small)
            List(tree, children: \.children) { node in
                let none = node.indices.allSatisfy(skipped.contains)
                let partial = !none && node.indices.contains(where: skipped.contains)
                HStack {
                    Button {
                        if none || partial {
                            skipped.subtract(node.indices)
                        } else {
                            skipped.formUnion(node.indices)
                        }
                    } label: {
                        Image(
                            systemName: none
                                ? "square" : partial ? "minus.square.fill" : "checkmark.square.fill"
                        )
                        .foregroundStyle(none ? Color.secondary : Color.accentColor)
                    }.buttonStyle(.plain).accessibilityLabel(node.name)
                        .accessibilityValue(none ? "Unchecked" : partial ? "Partially checked" : "Checked")
                    Label(node.name, systemImage: node.children == nil ? "doc" : "folder")
                        .lineLimit(1).truncationMode(.middle).help(node.name)
                    Spacer()
                    Text(bytes(node.size)).foregroundStyle(.secondary).monospacedDigit()
                }
            }.frame(height: 145).listStyle(.bordered)
        }
    }
}
