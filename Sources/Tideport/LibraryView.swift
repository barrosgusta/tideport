import QuickLook
import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct LibraryView: View {
    @Bindable var library: Library
    @AppStorage("inspector") private var inspecting = false

    private static let minSidebar: CGFloat = 180
    private static let maxSidebar: CGFloat = 300
    private static let minTransfers: CGFloat = 280
    private static let minInspector: CGFloat = 310
    static let minimumWindowWidth = minSidebar + minTransfers + minInspector

    @State private var availableWidth: CGFloat = 1140

    var body: some View {
        // Keep the split view's constraints stable during AppKit's sizing pass.
        // Only react to a committed window width, never a proposed child size.
        GeometryReader { _ in
            splitView(width: availableWidth)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width.rounded(.down)
        } action: { width in
            availableWidth = max(Self.minimumWindowWidth, width)
        }
    }

    private func splitView(width: CGFloat) -> some View {
        // Reserve 400 points for transfers when possible. As the window narrows,
        // shrink the inspector, then the sidebar, before using the compact transfer width.
        let preferredTransfers: CGFloat = 400
        let sideSpace = width - preferredTransfers
        let sidebarLimit =
            inspecting
            ? min(Self.maxSidebar, max(Self.minSidebar, sideSpace - Self.minInspector))
            : Self.maxSidebar
        let inspectorLimit = min(560, max(Self.minInspector, sideSpace - Self.maxSidebar))

        return NavigationSplitView {
            List(selection: $library.section) {
                Section("Library") {
                    ForEach(StatusFilter.allCases) { filter in
                        Label(filter.rawValue, systemImage: filter.symbol)
                            .badge(library.torrents.count(where: filter.includes))
                            .tag(SectionChoice.transfers(filter))
                    }
                }
                Section {
                    ForEach(library.categories, id: \.self) { name in
                        Label(name, systemImage: "folder").tag(SectionChoice.category(name))
                            .contextMenu {
                                Button("Edit Download Folder…") { library.editor = .categoryFolder(name) }
                            }
                    }
                    Button("New Category…", systemImage: "plus") { library.editor = .category }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                } header: {
                    Text("Categories")
                }
                Section("Smart Folders") {
                    ForEach(library.automation.folders) { folder in
                        Label(folder.name, systemImage: "folder.badge.gearshape")
                            .tag(SectionChoice.smart(folder.id, folder.name))
                            .contextMenu {
                                Button("Edit Smart Folder…") { library.editor = .rule(folder) }
                                Button("Remove Smart Folder", role: .destructive) {
                                    library.removeRule(folder)
                                }
                            }
                    }
                    Button("New Smart Folder…", systemImage: "plus") {
                        library.editor = .rule(DownloadRule(smart: true))
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
                if !library.tags.isEmpty {
                    Section("Tags") {
                        ForEach(library.tags, id: \.self) { name in
                            Label(name, systemImage: "tag").tag(SectionChoice.tag(name))
                        }
                    }
                }
                Section("Tools") {
                    Label(
                        "Automation",
                        systemImage: library.automation.paused ? "pause.circle" : "bolt.horizontal.circle"
                    )
                    .tag(SectionChoice.automation)
                    Label("Recovery", systemImage: "clock.arrow.circlepath")
                        .badge(library.recovery.count).tag(SectionChoice.recovery)
                    Label("RSS Feeds", systemImage: "dot.radiowaves.left.and.right").tag(SectionChoice.feeds)
                    Label("Execution Log", systemImage: "list.bullet.rectangle").tag(SectionChoice.log)
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $library.query, placement: .sidebar, prompt: "Search")
            .onChange(of: library.section) { library.selection = [] }
            .onChange(of: library.query) { library.selection.formIntersection(library.visible.map(\.id)) }
            // Apply this outside searchable so the split view receives the width limits.
            .navigationSplitViewColumnWidth(
                min: Self.minSidebar, ideal: min(220, sidebarLimit), max: sidebarLimit)
        } detail: {
            // Keep the table's intrinsic width out of the sidebar's layout negotiation.
            GeometryReader { _ in
                detailColumns(inspectorLimit: inspectorLimit)
            }
            .navigationTitle(library.section?.title ?? "All Transfers")
            .toolbar(id: "transfers.actions") { TransferToolbar(library: library, inspecting: $inspecting) }
            .navigationSplitViewColumnWidth(min: preferredTransfers, ideal: 920)
        }
        .dropDestination(for: URL.self) { urls, _ in
            library.receive(urls)
            return !urls.isEmpty
        }
        .quickLookPreview($library.previewURL)
        .sheet(item: $library.addition, onDismiss: library.presentNext) { item in
            AddView(library: library, draft: item)
        }
        .sheet(isPresented: $library.creator, onDismiss: library.presentNext) {
            CreatorView(library: library)
        }
        .sheet(item: $library.editor, onDismiss: library.presentNext) { editor in
            if case .rule(let rule) = editor {
                RuleEditor(library: library, rule: rule)
            } else if case .schedule(let item) = editor {
                DownloadSchedule(library: library, item: item, schedule: item.schedule ?? SpeedSchedule())
            } else if case .limits(let rows) = editor {
                SeedingLimitsView(library: library, rows: rows)
            } else {
                EditView(library: library, editor: editor)
            }
        }
        .sheet(item: $library.batch, onDismiss: library.presentNext) { batch in
            BatchView(library: library, batch: batch)
        }
        .sheet(
            isPresented: Binding(get: { !library.removal.isEmpty }, set: { if !$0 { library.removal = [] } }),
            onDismiss: library.presentNext
        ) {
            RemovalView(library: library, rows: library.removal)
        }
        .alert(
            "Couldn’t Complete Action",
            isPresented: Binding(
                get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(library.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func detailColumns(inspectorLimit: CGFloat) -> some View {
        if #available(macOS 27.3, *) {
            transfers
                .inspector(isPresented: $inspecting) {
                    InspectorView(library: library)
                        .inspectorColumnWidth(
                            min: Self.minInspector, ideal: min(350, inspectorLimit), max: inspectorLimit)
                }
        } else {
            // Older SwiftUI runtimes can loop while propagating the minimum size
            // of an inspector nested inside NavigationSplitView (macOS 27.0.1).
            HSplitView {
                transfers
                if inspecting {
                    InspectorView(library: library)
                        .frame(
                            minWidth: Self.minInspector, idealWidth: min(350, inspectorLimit),
                            maxWidth: inspectorLimit, maxHeight: .infinity)
                }
            }
        }
    }

    private var transfers: some View {
        VStack(spacing: 0) {
            if library.network.blocked {
                NetworkNotice(library: library)
                    .padding(.horizontal, 14).padding(.vertical, 10).background(.bar)
                Divider()
            }
            if !library.recovery.isEmpty && library.section != .recovery {
                HStack {
                    Label("\(library.recovery.count) to recover", systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Review") { library.section = .recovery }
                }.padding(10).background(.bar)
            }
            if !library.lowSpace.isEmpty {
                Label(
                    library.holds.values.contains("Low disk space")
                        ? "Low space · Downloads paused" : "Low disk space",
                    systemImage: "externaldrive.badge.exclamationmark"
                )
                .font(.callout).foregroundStyle(.orange).lineLimit(2).help(
                    library.lowSpace.sorted().joined(separator: "\n")
                )
                .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
            }
            if let notice = library.notice {
                HStack {
                    Label(notice, systemImage: "info.circle").font(.callout)
                    Spacer()
                    Button("Dismiss", systemImage: "xmark") { library.notice = nil }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }.padding(10).background(.bar)
            }
            switch library.section {
            case .automation: AutomationView(library: library)
            case .recovery: RecoveryView(library: library)
            case .feeds: FeedsView(library: library)
            case .log: LogView(library: library)
            default: TransferTable(library: library)
            }
            Divider()
            if library.showSpeeds {
                SpeedHistory(library: library)
                Divider()
            }
            StatusBar(library: library)
        }
        .frame(minWidth: Self.minTransfers, maxWidth: .infinity, maxHeight: .infinity)
    }

}

struct TransferTable: View {
    @Bindable var library: Library
    @State private var compact = false
    private static let compactRowHeight: CGFloat = 60
    @AppStorage("transferColumns") private var columns = TableColumnCustomization<Torrent>()

    var body: some View {
        let visible = library.visible
        Group {
            if compact {
                List(visible, selection: $library.selection) { torrent in
                    HStack(spacing: 12) {
                        Image(systemName: torrent.symbol).font(.title2).foregroundStyle(torrent.tint)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(torrent.name).lineLimit(1).truncationMode(.middle).help(torrent.name)
                                Spacer()
                                Text(torrent.progress, format: .percent.precision(.fractionLength(0)))
                                    .font(.caption).monospacedDigit()
                            }
                            TransferProgress(torrent: torrent)
                            ViewThatFits(in: .horizontal) {
                                details(torrent, showSize: true, showCategory: true)
                                details(torrent, showSize: false, showCategory: true)
                                details(torrent, showSize: false, showCategory: false)
                                Text(status(torrent))
                            }
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(minHeight: Self.compactRowHeight)
                    .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
                }
                .listStyle(.inset)
                // Back new rows with the full compact height even before the
                // first sizing pass, when selection moves to an inserted item.
                .environment(\.defaultMinListRowHeight, Self.compactRowHeight)
            } else {
                Table(
                    visible, selection: $library.selection, sortOrder: $library.sortOrder,
                    columnCustomization: $columns
                ) {
                    TableColumn("Name", value: \.name) { torrent in
                        HStack(spacing: 9) {
                            Image(systemName: torrent.symbol).foregroundStyle(torrent.tint)
                                .font(.title3).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(torrent.name).lineLimit(1).truncationMode(.middle).help(torrent.name)
                                statusLine(torrent, showCategory: columns[visibility: "category"] != .visible)
                                    .font(.caption).lineLimit(1)
                            }
                        }.padding(.vertical, 6)
                    }.width(min: 165, ideal: 250).customizationID("name")
                    TableColumn("Progress", value: \.progress) { item in
                        HStack {
                            TransferProgress(torrent: item)
                            Text(item.progress, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit().font(.caption).frame(width: 42, alignment: .trailing)
                        }
                    }.width(min: 100, ideal: 130).customizationID("progress")
                    transferColumns
                    additionalColumns
                }
                .alternatingRowBackgrounds(.disabled)
                .monospacedDigit()
            }
        }
        .onGeometryChange(for: Bool.self) {
            $0.size.width < 830
        } action: {
            compact = $0
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let rows = visible.filter { ids.contains($0.id) }
            if !rows.isEmpty { TransferActions(library: library, rows: rows) }
        } primaryAction: { ids in
            if let item = visible.first(where: { ids.contains($0.id) }) { item.reveal() }
        }
        .onDeleteCommand { library.removal = library.selected }
        .overlay {
            if visible.isEmpty {
                if !library.query.isEmpty {
                    ContentUnavailableView.search(text: library.query)
                } else if library.torrents.isEmpty {
                    ContentUnavailableView {
                        Label("No Transfers", systemImage: "tray.and.arrow.down")
                    } description: {
                        Text("Drag a torrent here or add a magnet link.")
                    } actions: {
                        HStack {
                            Button("Open Torrent…") { library.openFiles() }.buttonStyle(.borderedProminent)
                            Button("Add Link…") { library.addLink() }
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label("No Matching Transfers", systemImage: "line.3.horizontal.decrease")
                    } actions: {
                        Button("Show All Transfers") { library.section = .transfers(.all) }
                    }
                }
            }
        }
    }

    @TableColumnBuilder<Torrent, KeyPathComparator<Torrent>>
    private var transferColumns: some TableColumnContent<Torrent, KeyPathComparator<Torrent>> {
        TableColumn("Size", value: \.size) { Text(bytes($0.size)) }.width(min: 70, ideal: 83).customizationID(
            "size")
        TableColumn("Down", value: \.dlspeed) { Text($0.dlspeed == 0 ? "—" : rate($0.dlspeed)) }
            .width(min: 74, ideal: 92).customizationID("down")
        TableColumn("Up", value: \.upspeed) { Text($0.upspeed == 0 ? "—" : rate($0.upspeed)) }
            .width(min: 74, ideal: 92).customizationID("up")
        TableColumn("ETA", value: \.eta) { Text($0.remaining) }.width(min: 66, ideal: 85).customizationID(
            "eta")
        TableColumn("Ratio", value: \.ratio) {
            Text($0.ratio < 0 ? "∞" : $0.ratio.formatted(.number.precision(.fractionLength(2))))
        }.width(68).customizationID("ratio")
    }

    @TableColumnBuilder<Torrent, KeyPathComparator<Torrent>>
    private var additionalColumns: some TableColumnContent<Torrent, KeyPathComparator<Torrent>> {
        TableColumn("Seeds", value: \.numSeeds) { Text($0.numSeeds, format: .number) }
            .width(64).customizationID("seeds").defaultVisibility(.hidden)
        TableColumn("Peers", value: \.numLeechs) { Text($0.numLeechs, format: .number) }
            .width(64).customizationID("peers").defaultVisibility(.hidden)
        TableColumn("Uploaded", value: \.uploaded) { Text(bytes($0.uploaded)) }
            .width(95).customizationID("uploaded").defaultVisibility(.hidden)
        TableColumn("Category", value: \.category).customizationID("category").defaultVisibility(
            .hidden)
        TableColumn("Added", value: \.addedOn) {
            Text(Date(timeIntervalSince1970: Double($0.addedOn)), style: .date)
        }.width(105).customizationID("added").defaultVisibility(.hidden)
    }

    private func status(_ torrent: Torrent) -> String {
        library.storage.waitingForDrive(torrent.id)
            ? "Waiting for drive" : (library.holds[torrent.id] ?? torrent.status)
    }

    private func statusLine(_ torrent: Torrent, showCategory: Bool) -> some View {
        HStack(spacing: 6) {
            Text(status(torrent)).foregroundStyle(torrent.tint).layoutPriority(1)
            if showCategory && !torrent.category.isEmpty {
                Label(torrent.category, systemImage: "folder")
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: compact ? 116 : nil, alignment: .leading)
                    .fixedSize(horizontal: compact, vertical: false)
                    .help(torrent.category)
            }
        }
    }

    private func details(_ torrent: Torrent, showSize: Bool, showCategory: Bool) -> some View {
        HStack {
            statusLine(torrent, showCategory: showCategory)
            if showSize { Text(bytes(torrent.size)) }
            Spacer(minLength: 0)
            if torrent.dlspeed > 0 {
                Label(rate(torrent.dlspeed), systemImage: "arrow.down")
            }
            if torrent.upspeed > 0 {
                Label(rate(torrent.upspeed), systemImage: "arrow.up")
            }
        }
    }
}

extension Torrent {
    var symbol: String {
        if state == "networkHold" { return "pause.circle.fill" }
        if failed { return "exclamationmark.triangle.fill" }
        if stopped { return complete ? "checkmark.circle.fill" : "stop.circle" }
        if state.hasPrefix("queued") { return "clock.fill" }
        if state == "stalledDL" { return "pause.circle" }
        if state.hasPrefix("checking") { return "magnifyingglass.circle" }
        return complete ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
    }
    var tint: Color {
        if state == "networkHold" { return .orange }
        if failed { return .red }
        if state.hasPrefix("checking") || state == "moving" { return .purple }
        if state.hasPrefix("queued") || state == "stalledDL" { return .orange }
        if complete { return .green }
        return stopped ? .secondary : .accentColor
    }
    func reveal() {
        let url = URL(fileURLWithPath: contentPath.isEmpty ? savePath : contentPath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

struct StatusBar: View {
    let library: Library
    var body: some View {
        ViewThatFits(in: .horizontal) {
            if let stats = library.stats {
                HStack(spacing: 12) {
                    if case .bound(let name) = library.network {
                        Label("\(stats.connectionStatus) · \(name)", systemImage: "network")
                            .help("DHT nodes · \(stats.dhtNodes)")
                    } else {
                        Label(stats.connectionStatus.capitalized, systemImage: "network")
                            .help("DHT nodes · \(stats.dhtNodes)")
                    }
                    Text(library.torrents.count == 1 ? "1 transfer" : "\(library.torrents.count) transfers")
                    Spacer(minLength: 0)
                    Button("Transfer Speeds", systemImage: "chart.xyaxis.line") {
                        library.showSpeeds.toggle()
                    }
                    .buttonStyle(.plain).labelStyle(.iconOnly).help("Show or hide transfer speeds")
                    speedToggle
                    rates(stats)
                }
                HStack(spacing: 10) {
                    speedToggle
                    Spacer(minLength: 0)
                    rates(stats)
                }
                speedToggle.help("↓ \(rate(stats.dlInfoSpeed))  ↑ \(rate(stats.upInfoSpeed))")
            }
        }
        .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
    }

    private var speedToggle: some View {
        Button("Alternative Speed Limits", systemImage: library.alternate ? "tortoise.fill" : "tortoise") {
            library.perform { try await $0.toggleLimits() }
        }.labelStyle(.iconOnly).buttonStyle(.plain)
            .help(library.alternate ? "Use regular speed limits" : "Use alternative speed limits")
    }

    @ViewBuilder private func rates(_ stats: TransferStats) -> some View {
        Label(rate(stats.dlInfoSpeed), systemImage: "arrow.down").help(
            "Downloaded · \(bytes(stats.dlInfoData))")
        Label(rate(stats.upInfoSpeed), systemImage: "arrow.up").help(
            "Uploaded · \(bytes(stats.upInfoData))")
    }
}
