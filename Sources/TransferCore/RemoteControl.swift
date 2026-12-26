// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import TorrentBridge

/// Host only. A local stop, start, removal or engine restart invalidates the previous target.
package struct RemoteTarget: Decodable, Equatable, Sendable {
    package let id: String
    package let paused: Bool
    private let revision: UUID

    package init(id: String, paused: Bool) {
        self.id = id
        self.paused = paused
        revision = UUID()
    }
}

package enum RemoteAction: Equatable, Sendable {
    case pause([RemoteTarget])
    case resume([RemoteTarget])
    case limits(Bool)
}

package struct RemoteResult: Sendable {
    package let changed: Int
    package let message: String

    package static func holdMessage(_ value: String) -> String {
        switch value {
        case "Waiting for drive", "Low disk space", "On battery", "Outside schedule": value
        default: "On hold"
        }
    }

    package init(_ message: String, changed: Int = 0) {
        self.changed = changed
        self.message = message
    }
}

extension Engine {
    // Check the live engine, even when a controller holds an older dashboard snapshot.
    package func control(
        _ action: RemoteAction, onBattery: Bool, authorized: @Sendable () -> Bool
    ) throws -> RemoteResult {
        try Task.checkCancellation()
        try checkNetwork()
        guard authorized() else { return RemoteResult("Control access ended.") }
        guard !binding.status.blocked else { return RemoteResult("Confirm the network on the Mac first.") }
        powerChanged(onBattery: onBattery)

        let targets: [RemoteTarget]
        let pause: Bool
        switch action {
        case .limits(let enabled):
            guard !preferences.options.schedule.enabled else {
                return RemoteResult("A speed schedule is enabled on the Mac.")
            }
            guard enabled != profile.alternate else { return RemoteResult("Speed limits already changed.") }
            try update(preferences, alternate: enabled)
            return RemoteResult(
                enabled ? "Alternative limits enabled." : "Regular limits restored.", changed: 1)
        case .pause(let rows):
            targets = rows
            pause = true
        case .resume(let rows):
            targets = rows
            pause = false
        }

        let client = try session
        var changed = 0
        var reason = "Transfer changed. Check its current status."
        for target in targets {
            guard authorized(), !Task.isCancelled else {
                reason = "Control access ended."
                break
            }
            let id = target.id
            guard state.remoteTargets[id] == target, target.paused != pause,
                let row = state.rows[id], var item = profile.transfers[id], row.stopped == !pause,
                !row.failed, row.status != "Checking", state.moving[id] == nil,
                (item.manuallyStopped == true) == !pause
            else { continue }
            if let hold = item.automaticHold ?? reasonToPause(item, complete: row.complete) {
                reason = RemoteResult.holdMessage(hold)
                continue
            }
            if !pause && !row.complete {
                if item.paths.contains(where: { (Self.freeSpace($0) ?? -1) < (policy.resumeAt[$0] ?? 0) }) {
                    reason = "Low disk space"
                    continue
                }
                if item.schedule?.active(at: .now) == false {
                    reason = "Outside schedule"
                    continue
                }
            }
            do {
                try client.perform(pause ? .stop : .start, key: id, value: "", index: 0)
            } catch {
                reason = "Transfer unavailable."
                continue
            }
            // Save the pause as a stop. Only this running Mac session may resume it remotely.
            item.manuallyStopped = pause
            item.forced = false
            profile.transfers[id] = item
            state.remoteTargets[id] = RemoteTarget(id: id, paused: pause)
            changed += 1
        }
        guard changed > 0 else { return RemoteResult(reason) }
        state.reset = true
        policy.nextCheck = .now
        try persist()
        try client.checkpoint(false)
        let verb = pause ? "Paused" : "Resumed"
        let skipped = targets.count - changed
        let detail = skipped > 0 ? " \(skipped) skipped. \(reason)" : ""
        return RemoteResult(
            "\(verb) \(changed) \(changed == 1 ? "transfer" : "transfers").\(detail)", changed: changed)
    }
}
