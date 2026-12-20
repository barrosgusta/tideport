// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import TransferCore

extension Library {
    func removeRule(_ rule: DownloadRule) {
        var next = automation
        next.rules.removeAll { $0.id == rule.id }
        saveAutomation(next)
    }

    func saveAutomation(_ value: Automation) {
        perform { try await $0.setAutomation(value) }
    }

    func toggleAutomation() {
        var next = automation
        next.paused.toggle()
        saveAutomation(next)
    }

    func reorder(_ rule: DownloadRule, by offset: Int) {
        var next = automation
        let actions = next.actions
        guard let i = actions.firstIndex(of: rule), actions.indices.contains(i + offset),
            let first = next.rules.firstIndex(of: rule),
            let second = next.rules.firstIndex(of: actions[i + offset])
        else { return }
        next.rules.swapAt(first, second)
        saveAutomation(next)
    }
}

struct AutomationView: View {
    let library: Library
    @State private var history = false
    @State private var removing: DownloadRule?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $history) {
                    Text("Rules").tag(false)
                    Text("History").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button(
                    library.automation.paused ? "Resume Automation" : "Pause Automation",
                    systemImage: library.automation.paused ? "play" : "pause"
                ) {
                    library.toggleAutomation()
                }.labelStyle(.iconOnly).help(
                    library.automation.paused ? "Resume Automation" : "Pause Automation")
                Menu("New", systemImage: "plus") {
                    Button("Download Rule…") { library.editor = .rule(DownloadRule()) }
                    Button("Smart Folder…") { library.editor = .rule(DownloadRule(smart: true)) }
                }.labelStyle(.iconOnly).fixedSize().help("New rule or Smart Folder")
            }.padding(12)
            Divider()
            if library.automation.paused {
                Label("Automation paused", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background(.bar)
            }
            if history { eventList } else { ruleList }
        }
        .confirmationDialog(
            "Remove this rule?",
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { rule in
            Button("Remove", role: .destructive) { library.removeRule(rule) }
        } message: { rule in
            Text("Removing “\(rule.name)” leaves existing transfers and files unchanged.")
        }
    }

    private var ruleList: some View {
        List {
            Section {
                if library.automation.actions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Organize new downloads", systemImage: "tray.and.arrow.down").font(.headline)
                        Text(
                            "Route imports by name, size or file type. Preview matches before enabling a rule."
                        )
                        .foregroundStyle(.secondary)
                        Button("New Download Rule…") { library.editor = .rule(DownloadRule()) }
                    }.padding(.vertical, 8)
                }
                ForEach(library.automation.actions) { rule in ruleRow(rule) }
            } header: {
                Text("Download Rules")
            } footer: {
                Text("Rules run in order. Tags accumulate.").lineLimit(2)
            }
            Section("Smart Folders") {
                ForEach(library.automation.folders) { rule in ruleRow(rule) }
                Button("New Smart Folder…", systemImage: "plus") {
                    library.editor = .rule(DownloadRule(smart: true))
                }.buttonStyle(.link)
            }
            Section("Sources") {
                LabeledContent(
                    "RSS",
                    value: library.preferences?.rssProcessingEnabled == true
                        ? "Every \(library.preferences?.rssMinutes ?? 15) min" : "Off")
                LabeledContent("Watched folders", value: "\(library.storage.folders.count)")
                SettingsLink { Text("Manage Sources in Settings…") }
                Text(
                    "Automatic RSS downloads require an enabled RSS rule. The first scan skips existing articles."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
        }.listStyle(.inset)
    }

    private func ruleRow(_ rule: DownloadRule) -> some View {
        HStack(spacing: 10) {
            Image(systemName: rule.smart ? "folder.badge.gearshape" : "bolt.horizontal.circle")
                .font(.title2).foregroundStyle(.tint)
            Button {
                library.editor = .rule(rule)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.name).font(.headline).lineLimit(1)
                    Text(rule.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Edit \(rule.name)")
            if !rule.smart {
                Toggle(
                    "Enable \(rule.name)",
                    isOn: Binding(
                        get: { rule.enabled },
                        set: { enabled in
                            var next = library.automation
                            if let index = next.rules.firstIndex(of: rule) {
                                next.rules[index].enabled = enabled
                                library.saveAutomation(next)
                            }
                        })
                ).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            Menu("Options", systemImage: "ellipsis.circle") {
                Button("Edit…") { library.editor = .rule(rule) }
                if !rule.smart {
                    Button("Move Up") { library.reorder(rule, by: -1) }
                        .disabled(rule == library.automation.actions.first)
                    Button("Move Down") { library.reorder(rule, by: 1) }
                        .disabled(rule == library.automation.actions.last)
                }
                Divider()
                Button("Remove…", role: .destructive) { removing = rule }
            }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.padding(.vertical, 6)
    }

    private var eventList: some View {
        let events = library.events.filter {
            library.query.isEmpty
                || ($0.title + " " + $0.detail).localizedCaseInsensitiveContains(library.query)
        }
        return List(events) { event in
            HStack(alignment: .top, spacing: 10) {
                Image(
                    systemName: event.result == .failed
                        ? "exclamationmark.triangle"
                        : event.result == .ran ? "checkmark.circle" : "arrow.turn.up.right"
                )
                .foregroundStyle(
                    event.result == .failed
                        ? Color.orange : event.result == .ran ? Color.green : Color.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.title).font(.headline).lineLimit(2)
                    Text(event.detail).textSelection(.enabled)
                    Text(
                        "\(event.result.rawValue) · \(event.date.formatted(date: .abbreviated, time: .standard))"
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 5)
        }.overlay {
            if events.isEmpty { ContentUnavailableView("No Activity", systemImage: "clock") }
        }
    }
}

struct DownloadSchedule: View {
    let library: Library
    let item: Torrent
    @State var schedule: SpeedSchedule
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle).padding()
            Form {
                ScheduleSettings(schedule: $schedule, download: true)
            }.formStyle(.grouped).frame(height: 246)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    library.act(.schedule(schedule), on: [item])
                    dismiss()
                }.disabled(!schedule.valid).keyboardShortcut(.defaultAction)
            }.padding()
        }.frame(width: 500)
    }
}
