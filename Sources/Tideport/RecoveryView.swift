// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import TransferCore
import UniformTypeIdentifiers

struct RecoveryView: View {
    let library: Library
    @State private var replacement: RecoveryIssue?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        Group {
            if library.recovery.isEmpty {
                ContentUnavailableView(
                    "No Transfers to Recover", systemImage: "checkmark.circle",
                    description: Text(
                        "Tideport keeps a backup of the library and each transfer’s resume data."))
            } else {
                List {
                    Section {
                        ForEach(library.recovery) { issue in
                            VStack(alignment: .leading, spacing: 8) {
                                Label(
                                    issue.name,
                                    systemImage: issue.waitingForDrive
                                        ? "externaldrive" : "doc.badge.ellipsis"
                                )
                                .font(.headline).lineLimit(2).textSelection(.enabled)
                                Text(issue.destination).font(.caption).foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                Text(issue.problem).font(.callout).textSelection(.enabled)
                                ViewThatFits(in: .horizontal) {
                                    HStack { actions(issue) }
                                    VStack(alignment: .leading) { actions(issue) }
                                }.controlSize(.small)
                            }.padding(.vertical, 8)
                        }
                    } header: {
                        Text(
                            "Your other transfers can continue. Restoring from a backup or file leaves the transfer stopped for review."
                        )
                    }
                    Button("Show Resume Folder", systemImage: "folder") {
                        NSWorkspace.shared.open(library.recoveryFolder)
                    }
                }.disabled(busy)
            }
        }
        .confirmationDialog(
            "Restore from the original torrent?",
            isPresented: Binding(
                get: { replacement != nil }, set: { if !$0 { replacement = nil } }), presenting: replacement
        ) { issue in
            Button("Choose Torrent…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
                if panel.runModal() == .OK, let url = panel.url { recover(issue, file: url) }
            }
        } message: { _ in
            Text(
                "Tideport will keep the damaged resume data and all downloaded files. Check file priorities before restarting. The original selection will be reset."
            )
        }
        .alert(
            "Couldn’t Restore Transfer",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }
    @ViewBuilder private func actions(_ issue: RecoveryIssue) -> some View {
        Button("Retry") { recover(issue) }
        if !issue.waitingForDrive && issue.validKey {
            if issue.hasBackup { Button("Restore Backup") { recover(issue, backup: true) } }
            Button("Use .torrent…") { replacement = issue }
        }
    }
    private func recover(_ issue: RecoveryIssue, backup: Bool = false, file: URL? = nil) {
        busy = true
        Task {
            defer { busy = false }
            do {
                if let file {
                    try await library.engine.repair(issue.id, from: file)
                } else {
                    try await library.engine.retryRecovery(issue.id, backup: backup)
                }
                library.notice = "Restored \(issue.name)."
            } catch { failure = error.localizedDescription }
            await library.refresh(reset: true)
        }
    }
}
