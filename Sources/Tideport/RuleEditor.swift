// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import TransferCore

struct RuleEditor: View {
    let library: Library
    @State var rule: DownloadRule
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var saving = false
    @State private var articles = [RuleInput]()
    @State private var showPreview = false

    private var matches: [String] {
        let current = library.torrents.map(RuleInput.init)
        return (rule.smart ? current : current + articles).filter { rule.matches($0) }.map(\.name)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(
                    rule.smart ? "Smart Folder" : "Download Rule",
                    systemImage: rule.smart ? "folder.badge.gearshape" : "bolt.horizontal.circle"
                )
                .font(.title2.bold())
                Spacer()
                if !rule.smart { Toggle("Enabled", isOn: $rule.enabled).toggleStyle(.switch) }
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            Form {
                Section {
                    TextField(
                        "Name", text: $rule.name,
                        prompt: Text(rule.smart ? "Large downloads" : "Linux releases"))
                    Picker("Source", selection: $rule.source) {
                        ForEach(ImportSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.onChange(of: rule.source) {
                        rule.location = ""
                        if rule.source != .rss { rule.autoDownload = false }
                    }
                    if rule.source == .watched || rule.source == .rss {
                        location
                    }
                }
                conditions
                if !rule.smart {
                    actions
                    ScheduleSettings(schedule: $rule.schedule, download: true)
                    Section("On Completion") {
                        Toggle("Send a notification", isOn: $rule.completion.notify)
                        Toggle("Show in Finder", isOn: $rule.completion.reveal)
                        LabeledContent("Move to") { FolderField(path: $rule.completion.folder) }
                        Text(
                            "Leave the folder blank to keep files in place. Existing files are never replaced."
                        )
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.formStyle(.grouped)
            Divider()
            if let error { Text(error).foregroundStyle(.red).padding(.top, 8).lineLimit(3) }
            HStack {
                Button("Preview Matches", systemImage: "eye") { showPreview = true }
                    .disabled(!rule.conditions.allSatisfy(\.valid))
                    .popover(isPresented: $showPreview, arrowEdge: .top) { preview }
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(!rule.valid)
            }.padding(16)
        }.frame(width: 600, height: rule.smart ? 448 : 610)
            .disabled(saving).interactiveDismissDisabled(saving)
            .task { articles = await library.engine.feedSamples() }
    }

    private var location: some View {
        let choices = rule.source == .watched ? library.storage.folders.map(\.path) : library.feedURLs
        return Picker(rule.source == .watched ? "Folder" : "Feed", selection: $rule.location) {
            Text("All").tag("")
            ForEach(choices, id: \.self) { path in
                Text(path).lineLimit(1).truncationMode(.middle).tag(path)
            }
            if !rule.location.isEmpty && !choices.contains(rule.location) {
                Text("Unavailable").tag(rule.location)
            }
        }
    }

    private var conditions: some View {
        Section {
            HStack {
                Picker("Match", selection: $rule.matchAll) {
                    Text("All").tag(true)
                    Text("Any").tag(false)
                }.pickerStyle(.segmented).fixedSize()
                Spacer()
                Button("Add Condition", systemImage: "plus.circle") { rule.conditions.append(Condition()) }
                    .labelStyle(.iconOnly).buttonStyle(.plain).help("Add condition")
            }
            ForEach($rule.conditions) { $condition in
                ConditionRow(condition: $condition, smart: rule.smart) {
                    rule.conditions.removeAll { $0.id == condition.id }
                }
            }
            if rule.conditions.isEmpty {
                Text(
                    rule.source == .any
                        ? "Choose a source or add a condition." : "Matches every item from this source."
                )
                .foregroundStyle(.secondary)
            }
        } header: {
            Text("Conditions")
        } footer: {
            if !rule.matchAll { Text("Any inclusion can match. Exclusions always apply.") }
        }
    }

    @ViewBuilder private var actions: some View {
        Section {
            if rule.source == .rss {
                Toggle("Automatically download new matches", isOn: $rule.autoDownload)
                if rule.autoDownload {
                    Text(
                        "Only use trusted feeds. Existing articles are skipped on the first scan. Matching can contact torrent sources or peers for metadata."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("Category", selection: $rule.category) {
                Text("Keep current").tag("")
                ForEach(library.categories, id: \.self) { Text($0).tag($0) }
            }
            LabeledContent("Save to") { FolderField(path: $rule.destination) }
            TextField("Add tags", text: $rule.tags, prompt: Text("Comma-separated tags"))
            Picker("Queue", selection: $rule.priority) {
                ForEach(QueuePlacement.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } header: {
            Text("On Import")
        } footer: {
            Text("Choose at least one action. A custom folder overrides the category folder.")
        }
    }

    private var preview: some View {
        let names = matches
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(names.count) matches").font(.headline)
            Text(
                rule.smart
                    ? "Current transfers"
                    : "Current transfers and cached feed articles. Preview runs no actions."
            )
            .font(.callout).foregroundStyle(.secondary)
            if !names.isEmpty {
                List(Array(names.prefix(100).enumerated()), id: \.offset) { _, name in
                    Text(name).lineLimit(1).truncationMode(.middle)
                }.frame(height: min(220, CGFloat(names.count * 30 + 12)))
                if names.count > 100 { Text("Showing the first 100 matches.").font(.caption) }
            }
        }.padding().frame(width: 360)
    }

    private func save() {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                for path in [rule.destination, rule.completion.folder] where !path.isEmpty {
                    if let problem = await Destination.inspect(path).problem {
                        throw EngineFailure.rejected(problem)
                    }
                }
                if rule.completion.notify { try await IntegrationSettings.authorize() }
                var next = library.automation
                if let index = next.rules.firstIndex(where: { $0.id == rule.id }) {
                    next.rules[index] = rule
                } else {
                    next.rules.append(rule)
                }
                try await library.engine.setAutomation(next)
                await library.refresh()
                if rule.smart { library.section = .smart(rule.id, rule.name) }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ConditionRow: View {
    @Binding var condition: Condition
    let smart: Bool
    let remove: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Picker("Comparison", selection: $condition.exclude) {
                Text("Include").tag(false)
                Text("Exclude").tag(true)
            }.labelsHidden().frame(width: 100)
            Picker("Field", selection: $condition.field) {
                ForEach(Condition.Field.allCases.filter { smart || !$0.libraryOnly }, id: \.self) {
                    Text($0.rawValue).tag($0)
                }
            }.labelsHidden().frame(width: 165).onChange(of: condition.field) {
                condition.value = condition.field == .status ? StatusFilter.completed.rawValue : ""
            }
            if condition.field == .status {
                Picker("Status", selection: $condition.value) {
                    ForEach(StatusFilter.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }.labelsHidden()
            } else {
                TextField(condition.field.numeric ? "Number" : "Value", text: $condition.value)
                    .labelsHidden().textFieldStyle(.roundedBorder)
            }
            Button("Remove Condition", systemImage: "minus.circle", action: remove)
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help(
                    "Remove condition")
        }
    }
}
