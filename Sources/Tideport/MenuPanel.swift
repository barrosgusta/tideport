// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import TransferCore

struct MenuPanel: View {
    let library: Library
    var icon: NSImage? = nil
    @Environment(\.openWindow) private var openWindow
    private var rows: [Torrent] {
        library.torrents.sorted {
            if $0.complete != $1.complete { return !$0.complete }
            if $0.stopped != $1.stopped { return !$0.stopped }
            if $0.dlspeed != $1.dlspeed { return $0.dlspeed > $1.dlspeed }
            return $0.addedOn > $1.addedOn
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: icon ?? NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
                Text("Tideport").font(.headline)
                Spacer()
                SettingsLink { Label("Settings", systemImage: "gearshape") }.labelStyle(.iconOnly)
            }
            if let stats = library.stats, library.ready {
                if library.network.blocked {
                    NetworkNotice(library: library)
                } else if case .bound(let name) = library.network {
                    Label("Interface · \(name)", systemImage: "network").foregroundStyle(.secondary)
                }
                HStack(spacing: 18) {
                    Label(rate(stats.dlInfoSpeed), systemImage: "arrow.down.circle.fill").foregroundStyle(
                        .blue)
                    Label(rate(stats.upInfoSpeed), systemImage: "arrow.up.circle.fill").foregroundStyle(
                        .green)
                    Spacer()
                    Text("\(library.torrents.count) total").foregroundStyle(.secondary)
                }.monospacedDigit().font(.callout)
                Divider()
                if library.torrents.isEmpty {
                    Text("No transfers").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(
                        .vertical, 8)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(rows) { item in
                                HStack(spacing: 10) {
                                    Button {
                                        show()
                                        library.focus(item.id)
                                    } label: {
                                        VStack(spacing: 4) {
                                            HStack {
                                                Text(item.name).lineLimit(1).truncationMode(.middle)
                                                Spacer()
                                                Text(
                                                    item.progress,
                                                    format: .percent.precision(.fractionLength(0))
                                                ).monospacedDigit()
                                            }
                                            TransferProgress(torrent: item)
                                            HStack {
                                                Text(library.holds[item.id] ?? item.status).foregroundStyle(
                                                    item.tint)
                                                Spacer()
                                                Text(item.remaining)
                                            }.font(.caption).foregroundStyle(.secondary)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    Button(
                                        item.stopped ? "Resume" : "Pause",
                                        systemImage: item.stopped ? "play.fill" : "pause.fill"
                                    ) {
                                        library.act(item.stopped ? .start : .stop, on: [item])
                                    }.labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                                }.frame(height: 52)
                            }
                        }
                    }.frame(height: CGFloat(min(4, library.torrents.count)) * 64 - 10)
                }
                Divider()
                HStack {
                    Button("Pause All", systemImage: "pause.fill") {
                        library.act(.stop, on: library.torrents.filter { !$0.stopped })
                    }
                    .disabled(!library.torrents.contains { !$0.stopped })
                    Button("Resume All", systemImage: "play.fill") {
                        library.act(.start, on: library.torrents.filter(\.stopped))
                    }
                    .disabled(!library.torrents.contains(where: \.stopped))
                }.controlSize(.small)
                Toggle(
                    "Alternative Speed Limits", systemImage: "tortoise",
                    isOn: Binding(
                        get: { library.alternate },
                        set: { _ in library.perform { try await $0.toggleLimits() } })
                )
                .toggleStyle(.switch).controlSize(.small)
                HStack {
                    Button("Add Torrent…", systemImage: "plus") {
                        show()
                        library.openFiles()
                    }
                    Spacer()
                    Button("Add Magnet…", systemImage: "link") {
                        show()
                        library.addLink()
                    }
                }.disabled(library.addition != nil || library.batch != nil || library.editor != nil)
                Button(
                    library.automation.paused ? "Resume Automation" : "Pause Automation",
                    systemImage: library.automation.paused ? "play.circle" : "pause.circle"
                ) {
                    library.toggleAutomation()
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                if !library.recovery.isEmpty || !library.lowSpace.isEmpty {
                    Button("Review Issues", systemImage: "exclamationmark.triangle") {
                        show()
                        library.section = library.recovery.isEmpty ? .transfers(.all) : .recovery
                    }
                }
            } else {
                Text(library.failure ?? "Open Tideport to view your transfers.").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button("Show Transfers") { show() }
                Spacer()
                Button("Quit Tideport") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }.padding(16).frame(width: 342)
    }
    private func show() {
        openWindow(id: "transfers")
        NSApp.activate()
    }
}

extension Library {
    func focus(_ id: String) {
        section = .transfers(.all)
        query = ""
        Task { @MainActor in
            await Task.yield()
            self.selection = [id]
        }
    }
}
