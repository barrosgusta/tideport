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
                if open || !background || !hide {
                    #expect(policy == .regular)
                } else {
                    #expect(policy == .accessory)
                }
            }
        }
    }
}

@Test @MainActor func privateMenuFitsAlongsideWarnings() throws {
    _ = NSApplication.shared
    let library = try sampleLibrary()
    library.network = .confirm("utun4")
    library.lowSpace = ["a private path"]
    let panel = NSHostingView(rootView: MenuPanel(library: library, hideNames: true))
    #expect(panel.fittingSize.width == 342)
    #expect(panel.fittingSize.height < 600)
}
