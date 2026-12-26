// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Access belongs to one listener lifetime. Only the Mac can approve a request.
struct RemoteAccess {
    typealias Instant = ContinuousClock.Instant
    struct Invitation {
        let code = String(Int.random(in: 10_000_000...99_999_999))
        let expires: Instant
        var attempts = 5
    }
    enum Role: String, CaseIterable {
        case viewer = "Viewer"
        case controller = "Controller"
    }
    struct Browser: Identifiable {
        var controls: RemoteCommands?
        var role: Role { controls == nil ? .viewer : .controller }
        let id = UUID()
        let label: String
        let match = String(Int.random(in: 1000...9999))
        let key = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
        let created: Instant
        var lastSeen: Instant
    }

    private(set) var invitation: Invitation?
    private(set) var pending: Browser?
    private(set) var viewers: [Browser] = []
    var canInvite: Bool { viewers.count < 8 && pending == nil && invitation == nil }

    mutating func expire(at now: Instant) {
        if let invitation, now >= invitation.expires { self.invitation = nil }
        if let pending, now - pending.created >= .seconds(90) { self.pending = nil }
        viewers.removeAll {
            let expired = now - $0.lastSeen >= .seconds(900) || now - $0.created >= .seconds(43_200)
            if expired { $0.controls?.invalidate() }
            return expired
        }
    }

    mutating func invite(at now: Instant) {
        expire(at: now)
        guard canInvite else { return }
        invitation = Invitation(expires: now + .seconds(120))
    }

    mutating func cancel() {
        invitation = nil
        pending = nil
    }

    mutating func request(code: String, label: String, at now: Instant) -> Browser? {
        expire(at: now)
        guard var current = invitation else { return nil }
        guard code == current.code else {
            current.attempts -= 1
            invitation = current.attempts > 0 ? current : nil
            return nil
        }
        invitation = nil
        let name = label.filter { $0.isASCII && ($0.isLetter || $0.isNumber || " .-_".contains($0)) }
            .prefix(32).trimmingCharacters(in: .whitespaces)
        let browser = Browser(label: name.isEmpty ? "Browser" : name, created: now, lastSeen: now)
        pending = browser
        return browser
    }

    mutating func approve(_ id: UUID, role: Role = .viewer, at now: Instant) {
        expire(at: now)
        guard var browser = pending, browser.id == id else { return }
        pending = nil
        browser.lastSeen = now
        if role == .controller { browser.controls = RemoteCommands() }
        viewers.append(browser)
    }

    mutating func setRole(_ role: Role, for id: UUID, at now: Instant) {
        expire(at: now)
        guard let index = viewers.firstIndex(where: { $0.id == id }), viewers[index].role != role else {
            return
        }
        viewers[index].controls?.invalidate()
        viewers[index].controls = role == .controller ? RemoteCommands() : nil
    }

    mutating func revokeAll() {
        for browser in viewers { browser.controls?.invalidate() }
        self = RemoteAccess()
    }

    mutating func revoke(_ id: UUID) {
        viewers.first { $0.id == id }?.controls?.invalidate()
        if pending?.id == id { pending = nil }
        viewers.removeAll { $0.id == id }
    }

    enum Permission: Equatable {
        case denied, waiting, viewer, controller
    }

    mutating func permission(_ key: String, at now: Instant) -> Permission {
        expire(at: now)
        if pending?.key == key { return .waiting }
        guard let index = viewers.firstIndex(where: { $0.key == key }) else { return .denied }
        viewers[index].lastSeen = now
        return viewers[index].role == .controller ? .controller : .viewer
    }
}
