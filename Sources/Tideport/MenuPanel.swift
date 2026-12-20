// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import TransferCore

struct MenuPanel: View {
    let library: Library
    var hideNames = false
    var openTransfers: @MainActor () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var expanded = false

    var body: some View {
        let activity = MenuActivity(library.torrents, holds: library.holds, blocked: library.network.blocked)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "sailboat.fill").font(.body).accessibilityHidden(true)
                Text("Tideport").font(.callout)
                Spacer()
                if library.ready {
                    Text("\(activity.active.count) active").font(.callout).foregroundStyle(.secondary)
                }
                Menu("More", systemImage: "ellipsis") {
                    TransferMenu(library: library, inPanel: true, show: show)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly)
                .fixedSize().help("More actions and settings")
            }.foregroundStyle(.secondary)
            if let stats = library.stats, library.ready {
                HStack(spacing: 14) {
                    Label(rate(stats.dlInfoSpeed), systemImage: "arrow.down")
                        .accessibilityLabel("Download \(rate(stats.dlInfoSpeed))")
                    Label(rate(stats.upInfoSpeed), systemImage: "arrow.up")
                        .accessibilityLabel("Upload \(rate(stats.upInfoSpeed))")
                    Spacer(minLength: 0)
                    if library.alternate {
                        Image(systemName: "tortoise").accessibilityLabel("Alternative speed limits")
                    }
                }.monospacedDigit().font(.callout).foregroundStyle(.secondary).lineLimit(1)
                if library.network.blocked {
                    NetworkNotice(library: library)
                } else if case .bound(let name) = library.network {
                    Label("Interface · \(name)", systemImage: "network").foregroundStyle(.secondary)
                }
                if !library.lowSpace.isEmpty {
                    issue("Low disk space", symbol: "externaldrive.badge.exclamationmark") {
                        library.section = .transfers(.all)
                    }
                }
                if activity.failures > 0 {
                    issue("Transfer errors (\(activity.failures))", symbol: "exclamationmark.triangle") {
                        library.section = .transfers(.errors)
                    }
                }
                if !library.recovery.isEmpty {
                    issue("Review recovery (\(library.recovery.count))", symbol: "arrow.counterclockwise") {
                        library.section = .recovery
                    }
                }
                if library.torrents.isEmpty {
                    Text("No transfers").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(
                        .vertical, 6)
                } else {
                    if !activity.active.isEmpty {
                        rows(activity.active, limit: expanded ? 2 : 3)
                    }
                    if !activity.recent.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Recently completed").font(.caption.weight(.medium)).foregroundStyle(
                                .secondary)
                            ForEach(activity.recent) { entry in row(entry, recent: true) }
                        }
                    }
                    if !activity.other.isEmpty {
                        if activity.active.isEmpty && activity.recent.isEmpty {
                            rows(activity.other, limit: 4)
                        } else {
                            DisclosureGroup(
                                "Other transfers (\(activity.other.count))", isExpanded: $expanded
                            ) {
                                rows(activity.other, limit: 2)
                            }.font(.callout)
                        }
                    }
                }
            } else {
                Text(
                    library.failure == nil
                        ? "Open Tideport to view your transfers."
                        : "Engine unavailable. Open Tideport to reconnect."
                )
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Add Torrent…", systemImage: "plus") {
                    show()
                    library.openFiles()
                }.disabled(!library.canAddFromMenu)
                Spacer()
                Button("Show Transfers") {
                    library.section = .transfers(.all)
                    library.query = ""
                    show()
                }.keyboardShortcut("0", modifiers: .command)
            }.buttonStyle(.borderless).font(.callout).padding(.top, 3)
        }.padding(.horizontal, 14).padding(.vertical, 12).frame(width: 300)
    }

    private func issue(_ text: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            library.query = ""
            action()
            show()
        } label: {
            Label(text, systemImage: symbol)
        }.buttonStyle(.plain).foregroundStyle(.orange)
    }

    @ViewBuilder private func rows(_ entries: [MenuActivity.Entry], limit: Int) -> some View {
        if entries.count > limit {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(entries) { entry in row(entry) }
                }
            }.frame(height: CGFloat(limit * 60 - 8))
        } else {
            VStack(spacing: 10) {
                ForEach(entries) { entry in row(entry) }
            }
        }
    }

    private func row(_ entry: MenuActivity.Entry, recent: Bool = false) -> some View {
        MenuTransferRow(
            library: library, item: entry.item, title: entry.title(privateMode: hideNames), recent: recent
        ) {
            show()
            library.focus(entry.id)
        }
    }

    private func show() {
        dismiss()
        openTransfers()
    }
}

struct TransferMenu: View {
    let library: Library
    var inPanel = false
    let show: () -> Void

    private func showIssue(_ filter: StatusFilter) {
        library.section = .transfers(filter)
        library.query = ""
        show()
    }

    var body: some View {
        if !inPanel {
            Button("Show Transfers") {
                library.section = .transfers(.all)
                library.query = ""
                show()
            }.keyboardShortcut("0", modifiers: .command)
            switch library.network {
            case .unavailable(let name):
                Text("Transfers paused · \(name) unavailable")
            case .confirm(let name):
                Button("Resume on \(name)") {
                    library.perform { try await $0.confirmInterface(name) }
                }
            default: EmptyView()
            }
            if !library.lowSpace.isEmpty {
                Button("Low Disk Space…") { showIssue(.all) }
            }
            if library.torrents.contains(where: \.failed) {
                Button("Transfer Errors…") { showIssue(.errors) }
            }
            if !library.recovery.isEmpty {
                Button("Review Recovery…") {
                    library.section = .recovery
                    show()
                }
            }
            Divider()
            Button("Add Torrent…") {
                show()
                library.openFiles()
            }.disabled(!library.canAddFromMenu)
        }
        if library.ready {
            Button("Add Magnet…") {
                show()
                library.addLink()
            }.disabled(!library.canAddFromMenu)
            Divider()
            Button("Pause All") {
                library.act(.stop, on: library.torrents.filter { !$0.stopped })
            }.disabled(!library.torrents.contains { !$0.stopped })
            Button("Resume All") {
                library.act(.start, on: library.torrents.filter(\.stopped))
            }.disabled(library.network.blocked || !library.torrents.contains(where: \.stopped))
            Toggle(
                "Alternative Speed Limits",
                isOn: Binding(
                    get: { library.alternate }, set: { _ in library.perform { try await $0.toggleLimits() } })
            )
            Button(library.automation.paused ? "Resume Automation" : "Pause Automation") {
                library.toggleAutomation()
            }
            Divider()
        }
        SettingsLink { Text("Settings…") }
        Button("Quit Tideport") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

private struct MenuTransferRow: View {
    let library: Library
    let item: Torrent
    let title: String
    let recent: Bool
    let show: () -> Void
    @State private var hovering = false
    private enum Control { case transfer, toggle, finder }
    @FocusState private var focused: Control?

    private var detail: String {
        if library.holds[item.id] != nil { return "On hold" }
        if library.network.blocked { return "Network paused" }
        if item.complete && item.upspeed > 0 { return "Seeding · \(rate(item.upspeed))" }
        if item.dlspeed > 0 {
            let speed = rate(item.dlspeed)
            return item.remaining == "—" ? speed : "\(speed) · \(item.remaining) remaining"
        }
        return item.status
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: show) {
                if recent {
                    Label(title, systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(title).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(item.progress, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        TransferProgress(torrent: item)
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.contentShape(Rectangle())
                }
            }.buttonStyle(.plain).focused($focused, equals: .transfer)
            if hovering || focused != nil {
                HStack(spacing: 8) { actions }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    .transition(.opacity)
            }
        }
        .frame(height: recent ? 18 : 50)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { actions }
        .accessibilityActions { actions }
    }

    @ViewBuilder private var actions: some View {
        Button(item.stopped ? "Resume" : "Pause", systemImage: item.stopped ? "play.fill" : "pause.fill") {
            library.act(item.stopped ? .start : .stop, on: [item])
        }.focused($focused, equals: .toggle).disabled(item.stopped && library.network.blocked).help(
            item.stopped ? "Resume" : "Pause")
        Button("Show in Finder", systemImage: "folder") {
            guard let url = item.localURL() else {
                show()
                library.errorMessage = "This item isn’t available on disk."
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }.focused($focused, equals: .finder).help("Show in Finder")
    }
}

extension Library {
    fileprivate var canAddFromMenu: Bool {
        ready && addition == nil && batch == nil && editor == nil && !creator && removal.isEmpty
    }

    func focus(_ id: String) {
        section = .transfers(.all)
        query = ""
        Task { @MainActor in
            await Task.yield()
            self.selection = [id]
        }
    }
}
