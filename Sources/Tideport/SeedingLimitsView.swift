import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct SeedingLimits {
    enum Mode: String, CaseIterable {
        case inherit = "Use Defaults"
        case unlimited = "Unlimited"
        case custom = "Stop Seeding"
    }
    var mode: Mode = .inherit
    var useRatio = true
    var ratio = 2.0
    var useMinutes = false
    var minutes = 1440
    var useInactive = false
    var inactive = 60
    var matchAll = false

    init(_ row: Torrent? = nil) {
        guard let row else { return }
        let current = row.ratioLimit ?? -2
        let total = row.seedingTimeLimit ?? -2
        let idle = row.inactiveSeedingTimeLimit ?? -2
        if current == -1 && total == -1 && idle == -1 {
            mode = .unlimited
        } else if current >= 0 || total >= 0 || idle >= 0 {
            mode = .custom
            useRatio = current >= 0
            useMinutes = total >= 0
            useInactive = idle >= 0
            if useRatio { ratio = current }
            if useMinutes { minutes = total }
            if useInactive { inactive = idle }
            matchAll = row.shareLimitsMode == "MatchAll"
        }
    }

    var valid: Bool {
        mode != .custom
            || ((useRatio || useMinutes || useInactive)
                && (!useRatio || (ratio.isFinite && ratio > 0))
                && (!useMinutes || (1...Int(Int32.max)).contains(minutes))
                && (!useInactive || (1...Int(Int32.max)).contains(inactive)))
    }

    var parameters: [String: String] {
        let fallback = mode == .inherit ? "-2" : "-1"
        return [
            "ratioLimit": mode == .custom && useRatio ? String(ratio) : fallback,
            "seedingTimeLimit": mode == .custom && useMinutes ? String(minutes) : fallback,
            "inactiveSeedingTimeLimit": mode == .custom && useInactive ? String(inactive) : fallback,
            "shareLimitsMode": mode == .inherit ? "Default" : (matchAll ? "MatchAll" : "MatchAny"),
            "shareLimitAction": mode == .inherit ? "Default" : "Stop",
        ]
    }
}

struct SeedingLimitsView: View {
    let library: Library
    let rows: [Torrent]
    @State private var draft: SeedingLimits
    @State private var busy = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    init(library: Library, rows: [Torrent]) {
        self.library = library
        self.rows = rows
        _draft = State(initialValue: SeedingLimits(rows.count == 1 ? rows.first : nil))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Seeding Limits").font(.title2.bold())
            Text(rows.count == 1 ? rows[0].name : "Replace the limits for \(rows.count) transfers.")
                .lineLimit(2).foregroundStyle(.secondary)
            Picker("Limit", selection: $draft.mode) {
                ForEach(SeedingLimits.Mode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }.pickerStyle(.segmented).labelsHidden()
            if draft.mode == .custom {
                Grid(alignment: .leading, verticalSpacing: 10) {
                    GridRow {
                        Toggle("Share ratio", isOn: $draft.useRatio)
                        TextField("Ratio", value: $draft.ratio, format: .number).disabled(!draft.useRatio)
                    }
                    GridRow {
                        Toggle("Seeding time (minutes)", isOn: $draft.useMinutes)
                        TextField("Minutes", value: $draft.minutes, format: .number).disabled(
                            !draft.useMinutes)
                    }
                    GridRow {
                        Toggle("Inactive time (minutes)", isOn: $draft.useInactive)
                        TextField("Minutes", value: $draft.inactive, format: .number).disabled(
                            !draft.useInactive)
                    }
                }
                Picker("Stop when", selection: $draft.matchAll) {
                    Text("Any limit is reached").tag(false)
                    Text("All limits are reached").tag(true)
                }
                Text("Stopping keeps the transfer and its files.").foregroundStyle(.secondary).font(.caption)
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await library.engine.perform(.limits(draft.parameters), ids: rows.map(\.id))
                            await library.refresh()
                            dismiss()
                        } catch { failure = error.localizedDescription }
                    }
                }.keyboardShortcut(.defaultAction).disabled(!draft.valid)
            }
        }.padding(22).frame(width: 438).disabled(busy).interactiveDismissDisabled(busy)
    }
}
