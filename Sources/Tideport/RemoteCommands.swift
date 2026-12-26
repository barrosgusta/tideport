// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Synchronization
import TransferCore

/// One grant per approved controller. A browser can submit only an opaque, short-lived button ID.
/// Neither transfer identifiers nor the engine command vocabulary cross the browser boundary.
final class RemoteCommands: Sendable {
    enum Slot: Hashable {
        case transfer(String)
        case pauseAll, resumeAll, limits
    }
    typealias Options = [Slot: (label: String, action: RemoteAction, count: Int?)]

    struct Button: Encodable {
        let token: UUID
        let label: String
        let count: Int?
    }

    struct Command {
        let button: Button
        let action: RemoteAction
        let issued: ContinuousClock.Instant
    }

    private let active = Mutex(true)
    func invalidate() { active.withLock { $0 = false } }
    var isActive: Bool { active.withLock { $0 } }

    @MainActor private var commands = [Slot: Command]()

    @MainActor
    func publish(_ options: Options, at now: ContinuousClock.Instant) -> [Slot: Button] {
        var next = [Slot: Command]()
        for (slot, option) in options {
            if let previous = commands[slot], previous.action == option.action,
                now - previous.issued < .seconds(30)
            {
                next[slot] = previous
            } else {
                let button = Button(token: UUID(), label: option.label, count: option.count)
                next[slot] = Command(button: button, action: option.action, issued: now)
            }
        }
        commands = next
        return next.mapValues(\.button)
    }

    @MainActor
    func take(_ token: UUID, at now: ContinuousClock.Instant) -> Command? {
        guard isActive, let command = commands.values.first(where: { $0.button.token == token }),
            now - command.issued < .seconds(30)
        else { return nil }
        commands.removeAll()
        return command
    }
}

struct RemoteEvent: Identifiable {
    let id = UUID()
    let date = Date()
    let browser: String
    let action: String
    let result: String
}
