import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct TransferToolbar: CustomizableToolbarContent {
    let library: Library
    @Binding var inspecting: Bool
    var body: some CustomizableToolbarContent {
        let rows = library.selected
        ToolbarItem(id: "transfers.open") {
            Button("Open Torrent", systemImage: "plus") { library.openFiles() }.help("Open torrent (⌘O)")
        }.visibilityPriority(.high)
        ToolbarItem(id: "transfers.link") {
            Button("Add Link", systemImage: "link") { library.addLink() }.help("Add link (⌘L)")
        }
        ToolbarSpacer(.fixed)
        ToolbarItem(id: "transfers.start") {
            Button("Start", systemImage: "play.fill") { library.act(.start, on: rows) }
                .disabled(rows.isEmpty).help("Start selected transfers")
        }
        ToolbarItem(id: "transfers.stop") {
            Button("Stop", systemImage: "stop.fill") { library.act(.stop, on: rows) }
                .disabled(rows.isEmpty).help("Stop selected transfers")
        }
        ToolbarItem(id: "transfers.remove") {
            Button("Remove…", systemImage: "trash") { library.removal = rows }
                .disabled(rows.isEmpty).help("Remove selected transfers")
        }
        ToolbarItem(id: "transfers.more") {
            Menu("Transfer Options", systemImage: "ellipsis") {
                TransferActions(library: library, rows: rows)
            }.disabled(rows.isEmpty).help("Transfer options")
        }.visibilityPriority(.high)
        ToolbarSpacer(.fixed)
        ToolbarItem(id: "transfers.speed") {
            Button("Transfer Speeds", systemImage: "chart.xyaxis.line") { library.showSpeeds.toggle() }
                .help("Show or hide transfer speeds (⌥⌘S)")
        }
        ToolbarItem(id: "transfers.inspector") {
            Toggle("Inspector", systemImage: "sidebar.right", isOn: $inspecting)
                .help(inspecting ? "Hide inspector" : "Show inspector")
        }.visibilityPriority(.high)
        ToolbarItem(id: "transfers.refresh") {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await library.refresh(reset: true) } }
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "transfers.settings") {
            SettingsLink { Label("Settings", systemImage: "gearshape") }
        }.defaultCustomization(.hidden)
    }
}

struct TransferActions: View {
    let library: Library
    let rows: [Torrent]

    var body: some View {
        Button("Start", systemImage: "play.fill") { library.act(.start, on: rows) }
        Button("Stop", systemImage: "stop.fill") { library.act(.stop, on: rows) }
        let forced = !rows.isEmpty && rows.allSatisfy(\.forceStart)
        Button(forced ? "Return to Queue" : "Force Start", systemImage: "forward.fill") {
            library.act(.force(!forced), on: rows)
        }
        Menu("Queue", systemImage: "list.number") {
            Button("Move to Top") { library.act(.top, on: rows) }
            Button("Move Up") { library.act(.up, on: rows) }
            Button("Move Down") { library.act(.down, on: rows) }
            Button("Move to Bottom") { library.act(.bottom, on: rows) }
        }.disabled(library.preferences?.queueingEnabled != true)
        Divider()
        if rows.count == 1, let item = rows.first {
            FinderActions(library: library, item: item)
            Button("Download Schedule…", systemImage: "calendar.badge.clock") {
                library.editor = .schedule(item)
            }
            Button("Rename…", systemImage: "pencil") { library.editor = .rename(item) }
            Button("Copy Name", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.name, forType: .string)
            }
            Button(item.seqDl ? "Stop Sequential Download" : "Download Sequentially") {
                library.act(.sequential, on: rows)
            }
            Button(
                item.fLPiecePrio ? "Reset First and Last Piece Priority" : "Prioritize First and Last Pieces"
            ) {
                library.act(.firstLast, on: rows)
            }
        }
        Button("Copy Magnet Link", systemImage: "link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(rows.map(\.magnetUri).joined(separator: "\n"), forType: .string)
        }
        Menu("Category", systemImage: "folder.badge.gearshape") {
            Button("Uncategorized") { library.act(.category(""), on: rows) }
            ForEach(library.categories, id: \.self) { name in
                Button(name) { library.act(.category(name), on: rows) }
            }
        }
        Button("Seeding Limits…", systemImage: "timer") { library.editor = .limits(rows) }
        Button("Set Tags…", systemImage: "tag") { library.editor = .tags(rows) }
        Button("Move Files to…", systemImage: "folder") { library.move(rows) }
        Divider()
        Button("Force Recheck") { library.act(.recheck, on: rows) }
        Button("Reannounce") { library.act(.reannounce, on: rows) }
        Button("Remove…", systemImage: "trash", role: .destructive) { library.removal = rows }
    }
}
