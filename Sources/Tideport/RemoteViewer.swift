// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Network
import Observation

@MainActor @Observable
final class RemoteViewer {
    private(set) var origin: ViewerOrigin?
    private(set) var ready = false
    private(set) var boundPort: UInt16?
    private(set) var failure: String?
    var address = ""
    var showNames = false
    var access = RemoteAccess()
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
                        return respond(to: request, library: library)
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
        access = RemoteAccess()
        showNames = false
        ready = false
        boundPort = nil
        origin = nil
    }

    private func respond(to request: ViewerRequest, library: Library) -> ViewerResponse {
        if let page = ViewerResponse.pages[request.route] { return page }
        let now = ContinuousClock.now
        let denied = ViewerResponse("403 Forbidden")
        switch request.route {
        case "POST /pair":
            guard let code = request.headers["x-pair-code"],
                let browser = access.request(code: code, label: request.headers["x-browser"] ?? "", at: now)
            else { return denied }
            return .json(["key": browser.key, "match": browser.match])
        case "POST /status", "POST /leave":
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
            if permission == .waiting { return ViewerResponse("202 Accepted") }
            return .json(RemoteSnapshot(library, showNames: showNames))
        default: return ViewerResponse("404 Not Found")
        }
    }
}
