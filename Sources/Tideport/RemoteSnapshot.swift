// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import TransferCore

/// The only engine data allowed across the browser boundary. Never serialize a Torrent or an engine error.
struct RemoteSnapshot: Encodable {
    struct Row: Encodable {
        let name, status: String
        let progress: Int
        let down, up: Int64
        let eta: String?
    }

    let down, up: Int64
    let network: String?
    let limited: Bool
    let total, active: Int
    let rows: [Row]

    @MainActor
    init(_ library: Library, showNames: Bool) {
        down = library.stats?.dlInfoSpeed ?? 0
        up = library.stats?.upInfoSpeed ?? 0
        limited = library.alternate
        network =
            switch library.network {
            case .unavailable: "Selected network unavailable"
            case .confirm: "Waiting for network confirmation on the Mac"
            default: nil
            }

        // Bound response size even for large libraries. Preserve the original numbering across reordering.
        let items = library.torrents
        total = items.count
        let moving = items.indices.filter { StatusFilter.active.includes(items[$0]) }
        active = moving.count
        let indices =
            moving.prefix(100)
            + items.indices.lazy.filter {
                !StatusFilter.active.includes(items[$0])
            }.prefix(max(0, 100 - moving.count))
        rows = indices.map { index in
            let item = items[index]
            let hold = library.holds[item.id]
            let status: String
            if library.storage.waitingForDrive(item.id) {
                status = "Waiting for drive"
            } else if let hold {
                switch hold {
                case "Waiting for drive", "Low disk space", "On battery", "Outside schedule": status = hold
                default: status = "On hold"
                }
            } else if library.network.blocked && !item.stopped && !item.failed {
                status = "Network paused"
            } else {
                switch item.status {
                case "Error", "Missing files", "Getting metadata", "Completed", "Stopped", "Seeding",
                    "Downloading", "Stalled", "Queued", "Checking", "Moving", "Network paused":
                    status = item.status
                default: status = "Unknown"
                }
            }
            let name = showNames ? String(item.name.prefix(160)) : "Transfer \(index + 1)"
            return Row(
                name: name, status: status,
                progress: Int((min(1, max(0, item.progress)) * 100).rounded(.down)),
                down: item.dlspeed, up: item.upspeed,
                eta: status == "Downloading" && item.remaining != "—" ? item.remaining : nil)
        }
    }
}
