// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import SwiftUI
import Testing
import TransferCore

@testable import Tideport

@Test @MainActor func menuPrioritizesTrafficAndSortsByCompletionTime() throws {
    var rows = try sampleLibrary().torrents
    rows[4].completedOn = 1_800_000_000
    let activity = MenuActivity(rows, holds: [:], blocked: false)
    #expect(activity.active.map(\.item) == [rows[0], rows[1]])
    #expect(activity.recent.map(\.item) == [rows[4], rows[3]])
    #expect(activity.other.map(\.item) == [rows[2], rows[5]])
    #expect(activity.failures == 0)
    let held = MenuActivity(rows, holds: [rows[0].id: "Storage"], blocked: false)
    #expect(held.active.map(\.item) == [rows[1]])
    #expect(MenuActivity(rows, holds: [:], blocked: true).active.isEmpty)
    rows[4].completedOn = nil
    #expect(MenuActivity(rows, holds: [:], blocked: false).recent.map(\.item) == [rows[3]])
}

@Test @MainActor func menuUsesAnonymousLabelsAndOptionalSpeeds() throws {
    let library = try sampleLibrary()
    let activity = MenuActivity(library.torrents, holds: [:], blocked: false)
    for entry in activity.active + activity.other + activity.recent {
        #expect(entry.title(privateMode: true) == "Transfer \(entry.number)")
        #expect(entry.title(privateMode: false) == entry.item.name)
    }
    let normal = MenuBarStatus(library: library, showSpeeds: false)
    #expect(normal.count == 2 && normal.text == "2")
    let rates = MenuBarStatus(library: library, showSpeeds: true)
    #expect(rates.text.contains("↓") && rates.text.contains("↑") && rates.text.count < 20)
    library.lowSpace = ["a private path"]
    let warning = MenuBarStatus(library: library, showSpeeds: true)
    #expect(warning.symbol == "exclamationmark.triangle" && warning.text == rates.text)
    library.network = .unavailable("utun4")
    let blocked = MenuBarStatus(library: library, showSpeeds: true)
    #expect(blocked.symbol == "network.slash" && blocked.text.isEmpty)
    library.network = .confirm("utun4")
    #expect(MenuBarStatus(library: library, showSpeeds: true) == blocked)
}

@Test @MainActor func dockHidesOnlyWithAnotherWayBack() {
    for background in [false, true] {
        for hide in [false, true] {
            for open in [false, true] {
                let policy = AppDelegate.dockPolicy(background: background, hideDock: hide, windowOpen: open)
                #expect(
                    AppDelegate.dockPolicy(
                        background: background, hideDock: hide, windowOpen: open, settingsOpen: true)
                        == .regular)
                if open || !background || !hide {
                    #expect(policy == .regular)
                } else {
                    #expect(policy == .accessory)
                }
            }
        }
    }
}

@Test @MainActor func liveActivityIncludesOnlyCurrentDownloads() throws {
    let library = try sampleLibrary()
    let item = try #require(library.torrents.first)
    let state = try #require(DownloadSnapshot(library: library, hideNames: false)).state
    #expect(state.count == 1 && state.percent == 73)
    #expect(state.rows.map(\.name) == [item.name])
    #expect(state.rows.first?.percent == 73)
    let hidden = try #require(DownloadSnapshot(library: library, hideNames: true)).state
    #expect(hidden.privateMode && hidden.rows.map(\.name) == ["Download 1"])
    let data = try JSONEncoder().encode(hidden)
    #expect(data.count < 4096)
    let payload = String(decoding: data, as: UTF8.self)
    for field in [item.name, item.hash, item.savePath, item.category] {
        #expect(!payload.contains(field))
    }
    library.holds[item.id] = "Storage"
    #expect(DownloadSnapshot(library: library, hideNames: false) == nil)
    library.holds.removeAll()
    library.network = .unavailable("utun4")
    #expect(DownloadSnapshot(library: library, hideNames: false) == nil)
}

@Test @MainActor func privateMenuFitsAlongsideWarnings() throws {
    _ = NSApplication.shared
    let library = try sampleLibrary()
    library.network = .confirm("utun4")
    library.lowSpace = ["a private path"]
    let panel = NSHostingView(rootView: MenuPanel(library: library, hideNames: true))
    #expect(panel.fittingSize.width == 300)
    #expect(panel.fittingSize.height < 600)
}

@Test @MainActor func sailboatModeAndActivityCountAreIndependent() throws {
    for enabled in [true, false] {
        #expect(TransferMenuMode(background: false, liveEnabled: enabled) == .hidden)
    }
    #expect(TransferMenuMode(background: true, liveEnabled: false) == .dashboard)
    #expect(TransferMenuMode(background: true, liveEnabled: true) == .commands)
    let library = try sampleLibrary()
    let hidden = MenuBarStatus(library: library, showSpeeds: false, activityVisible: true)
    #expect(hidden.count == 2 && hidden.text.isEmpty)
    let speeds = MenuBarStatus(library: library, showSpeeds: true, activityVisible: true)
    #expect(speeds.text.hasPrefix("↓") && speeds.text.contains("↑"))
    let normal = MenuBarStatus(library: library, showSpeeds: false, activityVisible: false)
    #expect(normal.text == "2")
}
