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
        var button: RemoteCommands.Button?
        var reason: String?
    }

    let down, up: Int64
    let network: String?
    let limited: Bool
    let total, active: Int
    let rows: [Row]
    let controller: Bool
    let speedScheduled: Bool
    var pauseAll, resumeAll, limits: RemoteCommands.Button?

    @MainActor
    init(_ library: Library, showNames: Bool, controls: RemoteCommands? = nil) {
        down = library.stats?.dlInfoSpeed ?? 0
        up = library.stats?.upInfoSpeed ?? 0
        limited = library.alternate
        controller = controls != nil
        speedScheduled = library.preferences?.options.schedule.enabled == true
        network =
            switch library.network {
            case .unavailable: "Selected network unavailable"
            case .confirm: "Waiting for network confirmation on the Mac"
            default: nil
            }

        let items = library.torrents
        total = items.count
        let moving = items.indices.filter { StatusFilter.active.includes(items[$0]) }
        active = moving.count
        let indices =
            moving.prefix(100)
            + items.indices.lazy.filter {
                !StatusFilter.active.includes(items[$0])
            }.prefix(max(0, 100 - moving.count))

        func status(_ item: Torrent) -> String {
            if library.storage.waitingForDrive(item.id) { return "Waiting for drive" }
            if let hold = library.holds[item.id] { return RemoteResult.holdMessage(hold) }
            if library.network.blocked && !item.stopped && !item.failed { return "Network paused" }
            if item.stopped && item.remoteTarget?.paused == true { return "Paused remotely" }
            switch item.status {
            case "Error", "Missing files", "Getting metadata", "Completed", "Stopped", "Seeding",
                "Downloading", "Stalled", "Queued", "Checking", "Moving", "Network paused":
                return item.status
            default: return "Unknown"
            }
        }

        // Bulk actions include eligible transfers outside the 100 visible rows.
        var pausable = [RemoteTarget]()
        var resumable = [RemoteTarget]()
        func target(_ item: Torrent) -> RemoteTarget? {
            guard !library.network.blocked, let target = item.remoteTarget,
                library.holds[item.id] == nil, !library.storage.waitingForDrive(item.id),
                !item.failed, item.status != "Checking", item.status != "Moving",
                target.paused == item.stopped
            else { return nil }
            return target
        }

        var options = RemoteCommands.Options()
        var visible = [Row]()
        for index in indices {
            let item = items[index]
            let label = status(item)
            let name =
                showNames && item.name != item.hash ? String(item.name.prefix(160)) : "Transfer \(index + 1)"
            var row = Row(
                name: name, status: label,
                progress: Int((min(1, max(0, item.progress)) * 100).rounded(.down)),
                down: item.dlspeed, up: item.upspeed,
                eta: label == "Downloading" && item.remaining != "—" ? item.remaining : nil)
            if controller {
                if let transfer = target(item) {
                    options[.transfer(transfer.id)] =
                        transfer.paused
                        ? ("Resume", .resume([transfer]), nil) : ("Pause", .pause([transfer]), nil)
                } else if item.stopped && item.remoteTarget?.paused != true && library.holds[item.id] == nil
                    && !library.storage.waitingForDrive(item.id)
                {
                    row.reason = "Resume on Mac"
                }
            }
            visible.append(row)
        }
        if let controls, !library.network.blocked {
            for item in items {
                guard let transfer = target(item) else { continue }
                if transfer.paused { resumable.append(transfer) } else { pausable.append(transfer) }
            }
            if !pausable.isEmpty { options[.pauseAll] = ("Pause All", .pause(pausable), pausable.count) }
            if !resumable.isEmpty {
                options[.resumeAll] = ("Resume All", .resume(resumable), resumable.count)
            }
            if !speedScheduled {
                options[.limits] = (
                    limited ? "Use Regular Limits" : "Use Alternative Limits", .limits(!limited), nil
                )
            }
            let buttons = controls.publish(options, at: .now)
            for (position, index) in indices.enumerated() {
                visible[position].button = buttons[.transfer(items[index].id)]
            }
            pauseAll = buttons[.pauseAll]
            resumeAll = buttons[.resumeAll]
            limits = buttons[.limits]
        } else if let controls {
            _ = controls.publish([:], at: .now)
        }
        rows = visible
    }
}
