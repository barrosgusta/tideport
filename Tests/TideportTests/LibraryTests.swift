// SPDX-License-Identifier: GPL-2.0-or-later

import AppKit
import SwiftUI
import Testing
import TransferCore

@testable import Tideport

private let snapshots = ProcessInfo.processInfo.environment["TIDEPORT_SNAPSHOTS"]

@MainActor
private func sampleLibrary() throws -> Library {
    let library = Library(
        profile: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), localOnly: true)
    library.ready = true
    library.categories = ["Archives", "Linux", "Media"]
    let rows = [
        ("Fedora Workstation Live", "downloading", 0.73, "Linux", "arm64", 2_150_400_000),
        ("Blender Demo Files", "uploading", 1.0, "Media", "art", 824_000_000),
        ("OpenStreetMap Brazil", "stoppedDL", 0.42, "Archives", "maps", 1_400_000_000),
        ("Debian Network Installer", "stalledUP", 1.0, "Linux", "arm64", 703_000_000),
        ("Field Recordings", "stoppedUP", 1.0, "Media", "audio", 630_000_000),
        ("Public Domain Books", "queuedDL", 0.0, "Archives", "", 510_000_000),
    ]
    library.torrents = try rows.enumerated().map { index, item in
        let data: [String: Any] = [
            "name": item.0, "hash": String(repeating: String(index + 1), count: 40), "state": item.1,
            "category": item.3, "tags": item.4, "error": "", "magnetUri": "", "priority": index + 1,
            "progress": item.2, "savePath": "Downloads", "contentPath": "", "size": item.5,
            "dlspeed": index == 0 ? 5_324_800 : 0, "upspeed": index == 1 ? 482000 : 0, "ratio": item.2,
            "uploaded": 0, "downloaded": Int(Double(item.5) * item.2), "addedOn": 1_797_700_000 - index,
            "eta": index == 0 ? 109 : 8_640_000, "numSeeds": 14, "numLeechs": 3, "hasMetadata": true,
            "forceStart": false, "seqDl": false, "fLPiecePrio": false,
        ]
        return try JSONDecoder().decode(Torrent.self, from: JSONSerialization.data(withJSONObject: data))
    }
    library.stats = try JSONDecoder().decode(
        TransferStats.self,
        from: Data(
            #"""
            {"dlInfoSpeed":5324800,"upInfoSpeed":482000,"dlInfoData":0,"upInfoData":0,"connectionStatus":"connected","dhtNodes":310}
            """#.utf8))
    let end = Date(timeIntervalSince1970: 1_797_700_000)
    for index in 0...60 {
        let phase = Double(index) * 0.25
        let download = Int64(3_300_000 + 1_400_000 * sin(phase) + 500_000 * cos(phase * 3))
        let upload = Int64(780_000 + 340_000 * cos(phase * 1.6))
        let sample = try JSONDecoder().decode(
            TransferStats.self,
            from: JSONSerialization.data(
                withJSONObject: [
                    "dlInfoSpeed": download, "upInfoSpeed": upload, "dlInfoData": 0, "upInfoData": 0,
                    "connectionStatus": "connected", "dhtNodes": 310,
                ] as [String: Any]))
        library.recordSpeed(sample, at: end.addingTimeInterval(Double(index - 60)))
    }
    if let stats = library.stats { library.recordSpeed(stats, at: end) }
    return library
}

@Test @MainActor func selectionFollowsVisibility() throws {
    let library = try sampleLibrary()
    library.selection = [library.torrents[0].id, library.torrents[1].id]
    library.section = .transfers(.downloading)
    #expect(library.selected.map(\.name) == ["Fedora Workstation Live"])
    library.section = .tag("arm64")
    #expect(library.visible.count == 2)
    library.query = "deBIan"
    #expect(library.selected.isEmpty)
    #expect(library.visible.map(\.name) == ["Debian Network Installer"])
    library.query = ""
    library.section = .transfers(.stopped)
    #expect(library.visible.count == 2)
    library.section = .transfers(.seeding)
    #expect(library.visible.count == 2)
}

@Test(.enabled(if: snapshots != nil, "Set TIDEPORT_SNAPSHOTS to a local output directory"))
@MainActor func renderTransferList() async throws {
    let folder = URL(fileURLWithPath: try #require(snapshots))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    _ = NSApplication.shared
    // Exercise a width below the minimum transfer pane as an extra check for compact rows.
    for (name, width, height) in [
        ("light", 960, 544), ("dark", 960, 544), ("narrow", 550, 520), ("compact", 260, 464),
    ] {
        let library = try sampleLibrary()
        let appearance = try #require(NSAppearance(named: name == "dark" ? .darkAqua : .aqua))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        let list = VStack(spacing: 0) {
            TransferTable(library: library)
            Divider()
            if width > 600 {
                SpeedHistory(library: library)
                Divider()
            }
            StatusBar(library: library)
        }.background(Color(nsColor: .windowBackgroundColor)).environment(
            \.colorScheme, name == "dark" ? .dark : .light)
        let view = NSHostingView(rootView: list)
        window.contentView = view
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.displayIfNeeded()
        if let context = NSGraphicsContext(bitmapImageRep: rep), let layer = view.layer {
            context.cgContext.translateBy(x: 0, y: view.bounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            layer.render(in: context.cgContext)
        } else {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: folder.appending(path: name + ".png"))
        #expect(view.bounds.width >= CGFloat(width))
        window.close()
    }
}

@Test(arguments: [false, true])
@MainActor func libraryLimitsSidebarDuringResize(inspecting: Bool) async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(inspecting, forKey: "inspector")
    let library = Library()
    library.ready = true
    let root = LibraryView(library: library)
        .frame(minWidth: LibraryView.minimumWindowWidth, minHeight: 520)
        .defaultAppStorage(defaults)
    let controller = NSHostingController(rootView: root)
    // The test drives the window frame explicitly. Do not resize the host to its child.
    controller.sizingOptions = []
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1140, height: 774),
        styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentViewController = controller
    defer { window.close() }

    func firstSplit(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for child in view.subviews {
            if let split = firstSplit(in: child) { return split }
        }
        return nil
    }

    @MainActor func settle() async throws {
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        window.layoutIfNeeded()
    }

    window.setFrame(NSRect(x: 0, y: 0, width: 1140, height: 774), display: true)
    try await settle()
    let split = try #require(firstSplit(in: controller.view))
    let sidebar = try #require(split.arrangedSubviews.first)

    // The previous layout allowed a 1,059-point sidebar and only 81 points for transfers.
    split.setPosition(1059, ofDividerAt: 0)
    try await settle()
    #expect(sidebar.frame.width == 300)
    #expect(split.bounds.width == 1140)

    // Expand the graph with a populated library, then shrink to the compact layout.
    let sample = try sampleLibrary()
    library.torrents = sample.torrents
    library.stats = sample.stats
    if let stats = sample.stats { library.recordSpeed(stats) }
    library.showSpeeds = true
    try await settle()

    window.setFrame(NSRect(x: 0, y: 0, width: 770, height: 580), display: true)
    try await settle()
    #expect(split.bounds.width == 770)
    #expect((180...300).contains(sidebar.frame.width))
    func transferList(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.numberOfRows == sample.torrents.count { return table }
        for child in view.subviews {
            if let table = transferList(in: child) { return table }
        }
        return nil
    }
    let list = try #require(transferList(in: controller.view))
    let viewport = try #require(list.enclosingScrollView)
    #expect(viewport.frame.height > 150)
    #expect(list.frame.width >= 240)
    let graphHeight = viewport.frame.height
    library.showSpeeds = false
    try await settle()
    #expect(viewport.frame.height > graphHeight + 120)
    // Measure the space actually occupied by the list, including any content insets.
    // Both a native inspector and an inline split should reserve at least 310 points.
    let frame = list.convert(list.bounds, to: controller.view)
    #expect(frame.minX >= sidebar.frame.width - 1)
    #expect(frame.maxX <= split.bounds.width + 1)
    if inspecting {
        #expect(sidebar.frame.width == 180)
        #expect(split.bounds.width - frame.maxX >= 309)
        #expect(frame.width <= 281)
    } else {
        #expect(split.bounds.width - sidebar.frame.width >= 470)
        #expect(frame.width >= 430)
    }

    window.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 800), display: true)
    try await settle()
    split.setPosition(150, ofDividerAt: 0)
    try await settle()
    #expect(sidebar.frame.width == 180)
}

@Test @MainActor func dockProgressExcludesQueuedPausedAndComplete() throws {
    let rows = try sampleLibrary().torrents
    let summary = DockSummary(rows, holds: [:])
    #expect(summary.count == 1)
    #expect(summary.receiving)
    #expect(abs((summary.progress ?? 0) - 0.73) < 0.001)
    let inactive = DockSummary(rows, holds: [rows[0].id: "On battery"])
    #expect(inactive.count == 0 && inactive.progress == nil && !inactive.receiving)
}

@Test(.enabled(if: snapshots != nil, "Set TIDEPORT_SNAPSHOTS to a local output directory"))
@MainActor func renderMenuPanel() async throws {
    _ = NSApplication.shared
    let library = try sampleLibrary()
    let icon = ProcessInfo.processInfo.environment["TIDEPORT_TEST_ICON"].flatMap {
        NSImage(contentsOfFile: $0)
    }
    let view = NSHostingView(
        rootView: MenuPanel(library: library, icon: icon)
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light))
    let folder = URL(fileURLWithPath: try #require(snapshots))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 342, height: 550), styleMask: .borderless, backing: .buffered,
        defer: false)
    window.appearance = NSAppearance(named: .aqua)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = view
    window.setContentSize(view.fittingSize)
    window.layoutIfNeeded()
    try await Task.sleep(for: .milliseconds(250))
    view.layoutSubtreeIfNeeded()
    #expect(view.bounds.width <= 346 && view.bounds.height < 630)
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.displayIfNeeded()
    if let context = NSGraphicsContext(bitmapImageRep: rep), let layer = view.layer {
        context.cgContext.translateBy(x: 0, y: view.bounds.height)
        context.cgContext.scaleBy(x: 1, y: -1)
        layer.render(in: context.cgContext)
    } else {
        view.cacheDisplay(in: view.bounds, to: rep)
    }
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try png.write(to: folder.appending(path: "menu.png"))
}

@Test @MainActor func smartFolderFollowsLibraryAndSearch() throws {
    let library = try sampleLibrary()
    var folder = DownloadRule(smart: true)
    folder.name = "Large archives"
    folder.conditions[0].field = .larger
    folder.conditions[0].value = "1024"
    library.automation.rules = [folder]
    library.section = .smart(folder.id, folder.name)
    #expect(library.visible.map(\.name) == ["Fedora Workstation Live", "OpenStreetMap Brazil"])
    library.query = "Fedora"
    #expect(library.visible.count == 1)
    library.query = ""
    folder.conditions[0].field = .inactive
    folder.conditions[0].value = "7"
    let time = Date(timeIntervalSince1970: Double(library.torrents[0].addedOn) + 86400 * 8)
    #expect(!folder.matches(RuleInput(library.torrents[0]), now: time))
    #expect(folder.matches(RuleInput(library.torrents[2]), now: time))
    folder.name = "Low ratio"
    folder.conditions[0].field = .ratio
    folder.conditions[0].value = "0.5"
    library.automation.rules = [folder]
    #expect(library.section?.title == "Low ratio")
    #expect(library.visible.count == 2)
    library.automation.rules = []
    #expect(library.section == .transfers(.all))
}

@Test(.enabled(if: snapshots != nil, "Set TIDEPORT_SNAPSHOTS to a local output directory"))
@MainActor func renderAutomation() async throws {
    _ = NSApplication.shared
    let library = try sampleLibrary()
    var rule = DownloadRule()
    rule.name = "Linux releases"
    rule.source = .rss
    rule.enabled = true
    rule.autoDownload = true
    rule.category = "Linux"
    rule.tags = "arm64"
    rule.conditions[0].value = "Fedora"
    var exclude = Condition()
    exclude.value = "beta"
    exclude.exclude = true
    rule.conditions.append(exclude)
    var smart = DownloadRule(smart: true)
    smart.name = "Large downloads"
    smart.conditions[0].field = .larger
    smart.conditions[0].value = "1024"
    library.automation.rules = [rule, smart]
    let folder = URL(fileURLWithPath: try #require(snapshots))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, width, height) in [
        ("rule", 600, 610), ("automation", 620, 510), ("automation-narrow", 280, 455), ("folder", 600, 448),
    ] {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = Group {
            if name == "rule" {
                RuleEditor(library: library, rule: rule)
            } else if name == "folder" {
                RuleEditor(library: library, rule: smart)
            } else {
                AutomationView(library: library)
            }
        }.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light)
        let view = NSHostingView(rootView: content)
        window.contentView = view
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(180))
        view.layoutSubtreeIfNeeded()
        #expect(view.bounds.width <= CGFloat(width + 2))
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.displayIfNeeded()
        if let context = NSGraphicsContext(bitmapImageRep: rep), let layer = view.layer {
            context.cgContext.translateBy(x: 0, y: view.bounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            layer.render(in: context.cgContext)
        } else {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: folder.appending(path: name + ".png"))
    }
}
