// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Network
import Observation
import TransferCore

@MainActor @Observable
final class RemoteViewer {
    private(set) var origin: ViewerOrigin?
    private(set) var ready = false
    private(set) var boundPort: UInt16?
    private(set) var failure: String?
    var address = ""
    var showNames = false
    var access = RemoteAccess()
    private(set) var history = [RemoteEvent]()
    @ObservationIgnored private var controlling = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var connections = 0

    func start(_ library: Library, port: UInt16 = ViewerOrigin.port) {
        guard origin == nil, library.ready else { return }
        guard let configured = ViewerOrigin(address) else {
            failure = "Enter a private HTTPS address without a path, or leave it blank for local access."
            return
        }
        guard ViewerResponse.pages.count == 3 else {
            failure = "The viewer files are missing. Reinstall Tideport."
            return
        }
        failure = nil
        origin = configured
        let id = generation
        task = Task { [weak self, weak library] in
            do {
                let listener = try ViewerTransport.listener(port: port)
                listener.onStateUpdate { [weak self] source, state in
                    guard let self, generation == id else { return }
                    switch state {
                    case .ready:
                        boundPort = source.port?.rawValue
                        ready = true
                    case .failed, .waiting: failed(id)
                    default: break
                    }
                }
                try await listener.run { [weak self, weak library] connection in
                    guard let self, generation == id, connections < 16 else { return }
                    connections += 1
                    defer { connections -= 1 }
                    await ViewerTransport.serve(connection, origin: configured) {
                        [weak self, weak library] request in
                        guard let self, generation == id, ready, let library, library.ready else {
                            return ViewerResponse("503 Service Unavailable")
                        }
                        return await respond(to: request, library: library)
                    }
                }
            } catch {
                self?.failed(id)
            }
        }
    }

    private func failed(_ id: UUID) {
        guard id == generation else { return }
        stop()
        failure = "Couldn’t start the viewer. Check that port \(ViewerOrigin.port) is available and retry."
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        access.revokeAll()
        showNames = false
        ready = false
        boundPort = nil
        origin = nil
    }

    func clearHistory() { history.removeAll() }

    private func control(
        _ request: ViewerRequest, browser: RemoteAccess.Browser, library: Library
    ) async -> ViewerResponse {
        guard let controls = browser.controls, controls.isActive else {
            return ViewerResponse("403 Forbidden")
        }
        guard !controlling else { return ViewerResponse("409 Conflict") }
        guard let raw = request.headers["x-tideport-action"], let token = UUID(uuidString: raw),
            let command = controls.take(token, at: .now)
        else { return ViewerResponse("409 Conflict") }
        controlling = true
        defer { controlling = false }
        let targets: [RemoteTarget]
        switch command.action {
        case .pause(let items), .resume(let items): targets = items
        case .limits: targets = []
        }
        let result: RemoteResult
        if library.network.blocked {
            result = RemoteResult("Confirm the network on the Mac first.")
        } else if targets.contains(where: { library.storage.waitingForDrive($0.id) }) {
            result = RemoteResult("Waiting for drive")
        } else {
            do {
                result = try await library.engine.control(
                    command.action, onBattery: library.desktop.onBattery
                ) {
                    controls.isActive && command.issued.duration(to: .now) < .seconds(30)
                }
            } catch {
                result = RemoteResult("Couldn’t confirm this change. Check Tideport on the Mac.")
            }
            await library.refresh(reset: true)
        }
        history.insert(
            RemoteEvent(browser: browser.label, action: command.button.label, result: result.message), at: 0)
        if history.count > 50 { history.removeLast() }
        guard controls.isActive else { return ViewerResponse("403 Forbidden") }
        return .json(["message": result.message])
    }

    private func respond(to request: ViewerRequest, library: Library) async -> ViewerResponse {
        if let page = ViewerResponse.pages[request.route] { return page }
        let now = ContinuousClock.now
        let denied = ViewerResponse("403 Forbidden")
        switch request.route {
        case "POST /pair":
            guard let code = request.headers["x-pair-code"],
                let browser = access.request(code: code, label: request.headers["x-browser"] ?? "", at: now)
            else { return denied }
            return .json(["key": browser.key, "match": browser.match])
        case "POST /status", "POST /leave", "POST /control":
            guard let auth = request.headers["authorization"], auth.hasPrefix("Bearer ") else {
                return denied
            }
            let key = String(auth.dropFirst(7))
            let permission = access.permission(key, at: now)
            guard permission != .denied else { return denied }
            if request.route == "POST /leave" {
                if let browser = access.pending, browser.key == key { access.revoke(browser.id) }
                if let browser = access.viewers.first(where: { $0.key == key }) { access.revoke(browser.id) }
                return ViewerResponse("204 No Content")
            }
            if permission == .waiting {
                return request.route == "POST /status" ? ViewerResponse("202 Accepted") : denied
            }
            guard let browser = access.viewers.first(where: { $0.key == key }) else { return denied }
            if request.route == "POST /control" {
                guard permission == .controller else { return denied }
                return await control(request, browser: browser, library: library)
            }
            return .json(RemoteSnapshot(library, showNames: showNames, controls: browser.controls))
        default: return ViewerResponse("404 Not Found")
        }
    }
}
