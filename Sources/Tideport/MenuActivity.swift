// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import TransferCore

struct MenuActivity {
    struct Entry: Identifiable {
        let item: Torrent
        let number: Int
        var id: String { item.id }
        func title(privateMode: Bool) -> String {
            privateMode ? "Transfer \(number)" : item.name
        }
    }

    var active = [Entry]()
    var recent = [Entry]()
    var other = [Entry]()
    var failures = 0

    init(_ rows: [Torrent], holds: [String: String], blocked: Bool) {
        for (index, row) in rows.enumerated() {
            let entry = Entry(item: row, number: index + 1)
            if row.failed { failures += 1 }
            if !blocked && Self.isActive(row, holds: holds) {
                active.append(entry)
            } else if row.complete && !row.failed && row.state != "moving"
                && !row.state.hasPrefix("checking") && (row.completedOn ?? 0) > 0
            {
                // Only retain the newest three dates. Avoid sorting an entire seed library.
                let position =
                    recent.firstIndex { ($0.item.completedOn ?? 0) < (row.completedOn ?? 0) } ?? recent.count
                if position < 3 {
                    recent.insert(entry, at: position)
                    if recent.count > 3 { other.append(recent.removeLast()) }
                } else {
                    other.append(entry)
                }
            } else {
                other.append(entry)
            }
        }
    }

    static func isActive(_ item: Torrent, holds: [String: String]) -> Bool {
        guard holds[item.id] == nil, !item.stopped, !item.failed,
            !item.state.hasPrefix("queued"), !item.state.hasPrefix("checking"),
            item.state != "networkHold", item.state != "moving"
        else { return false }
        return StatusFilter.active.includes(item)
    }
}

enum TransferMenuMode: Equatable {
    case hidden, commands, dashboard

    init(background: Bool, liveEnabled: Bool) {
        self = background ? (liveEnabled ? .commands : .dashboard) : .hidden
    }
}

struct MenuBarStatus: Equatable {
    let count: Int
    let symbol: String
    let text: String

    @MainActor init(library: Library, showSpeeds: Bool, activityVisible: Bool = false) {
        let available = library.ready && !library.network.blocked
        let rows = library.torrents
        let holds = library.holds
        count = available ? rows.count { MenuActivity.isActive($0, holds: holds) } : 0
        if library.network.blocked {
            symbol = "network.slash"
        } else if library.failure != nil || !library.lowSpace.isEmpty || !library.recovery.isEmpty
            || rows.contains(where: \.failed)
        {
            symbol = "exclamationmark.triangle"
        } else {
            symbol = count > 0 ? "sailboat.fill" : "sailboat"
        }
        var parts = [String]()
        if count > 0 && !activityVisible { parts.append(String(count)) }
        if showSpeeds, available, let stats = library.stats {
            parts.append("↓\(Self.compact(stats.dlInfoSpeed)) ↑\(Self.compact(stats.upInfoSpeed))")
        }
        text = parts.joined(separator: " ")
    }

    private static func compact(_ bytes: Int64) -> String {
        let units = ["B", "K", "M", "G", "T", "P", "E"]
        var value = Double(max(0, bytes))
        var index = 0
        while value >= 999.5 && index < units.count - 1 {
            value /= 1000
            index += 1
        }
        return value.formatted(.number.precision(.fractionLength(0...(value < 10 ? 1 : 0)))) + units[index]
    }
}
