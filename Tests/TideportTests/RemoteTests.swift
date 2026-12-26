// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Network
import Testing
import TransferCore

@testable import Tideport

@Test func remoteAccessRequiresFreshInvitationAndMacApproval() throws {
    var access = RemoteAccess()
    let now = ContinuousClock.now
    access.invite(at: now)
    let expired = try #require(access.invitation)
    #expect(access.request(code: expired.code, label: "", at: expired.expires) == nil)
    access.invite(at: now)
    let firstCode = try #require(access.invitation?.code)
    for _ in 0..<5 { #expect(access.request(code: "-", label: "", at: now) == nil) }
    #expect(access.request(code: firstCode, label: "", at: now) == nil)

    func pair() throws -> RemoteAccess.Browser {
        access.invite(at: now)
        let code = try #require(access.invitation?.code)
        let result = access.request(code: code, label: "Phone", at: now)
        let browser = try #require(result)
        #expect(access.request(code: code, label: "Replay", at: now) == nil)
        #expect(access.permission(browser.key, at: now) == .waiting)
        return browser
    }

    let timedOut = try pair()
    access.approve(timedOut.id, at: now + .seconds(90))
    #expect(access.permission(timedOut.key, at: now) == .denied)
    let denied = try pair()
    access.revoke(denied.id)
    #expect(access.permission(denied.key, at: now) == .denied)
    let first = try pair()
    access.approve(denied.id, at: now)
    #expect(access.permission(first.key, at: now) == .waiting)
    access.approve(first.id, at: now)
    let second = try pair()
    access.approve(second.id, at: now)
    access.revoke(first.id)
    #expect(access.permission(first.key, at: now) == .denied)
    #expect(access.permission(second.key, at: now) == .viewer)
    #expect(access.permission(second.key, at: now + .seconds(900)) == .denied)
    let third = try pair()
    access.approve(third.id, at: now)
    for time in stride(from: 600, to: 43200, by: 600) {
        #expect(access.permission(third.key, at: now + .seconds(time)) == .viewer)
    }
    #expect(access.permission(third.key, at: now + .seconds(43200)) == .denied)
}

@Test func remoteHTTPAcceptsOnlyExactOriginsAndBodylessRequests() throws {
    for invalid in [
        "http://example.test", "https://abc.example/a", "https://user@example.test",
        "https://a.test#secret", "https://a.test?x", "https://a.test:0", "https://a.test:65536",
        "https://*.example", "https://a..b", "https://a:b@b", "https://a.test:443/path",
    ] { #expect(ViewerOrigin(invalid) == nil) }
    let origin = try #require(ViewerOrigin("https://Mac.Example:443/"))
    #expect(origin.url.absoluteString == "https://mac.example")
    let prefix = "POST /status HTTP/1.1\r\nHost: mac.example\r\n"
    let valid = prefix + "Origin: https://mac.example\r\n"
    #expect(ViewerRequest(Data((valid + "\r\n").utf8), origin: origin)?.route == "POST /status")
    for bad in [
        prefix, prefix + "Origin: null\r\n", prefix + "Origin: https://other.test\r\n",
        valid + "Host: mac.example\r\n", valid + "Transfer-Encoding: chunked\r\n",
        valid + " Content-Length: 1\r\n", valid + "Content-Length: 1\r\n",
        valid + "Sec-Fetch-Site: cross-site\r\n",
        valid + "X: " + String(repeating: "a", count: 8192) + "\r\n",
    ] { #expect(ViewerRequest(Data((bad + "\r\n").utf8), origin: origin) == nil) }
}

@Test @MainActor func remoteSnapshotRedactsSensitiveDataAndReportsHolds() throws {
    let library = try sampleLibrary()
    let item = library.torrents[0]
    library.holds[item.id] = "Outside schedule"
    library.holds[library.torrents[2].id] = "/private/path"
    library.network = .unavailable("private-interface")
    let data = RemoteSnapshot(library, showNames: false)
    #expect(data.rows[0].status == "Outside schedule")
    #expect(data.rows[1].status == "Network paused")
    #expect(data.rows[2].status == "On hold")
    let json = String(decoding: try JSONEncoder().encode(data), as: UTF8.self)
    for secret in [
        item.name, item.hash, item.savePath, item.category, "magnetUri", "private-interface", "/private/path",
        "savePath", "error", "category", "tags",
    ] { #expect(!json.contains(secret)) }
    #expect(RemoteSnapshot(library, showNames: true).rows[0].name == item.name)
    #expect(RemoteSnapshot(try sampleLibrary(extraDownloads: 110), showNames: false).rows.count == 100)
    library.torrents = []
    #expect(RemoteSnapshot(library, showNames: false).rows.isEmpty)
}

@MainActor
private func waitForViewer(_ remote: RemoteViewer) async throws -> UInt16 {
    for _ in 0..<200 where !remote.ready && remote.failure == nil {
        try await Task.sleep(for: .milliseconds(20))
    }
    return try #require(remote.boundPort)
}

private func fetchViewer(_ port: UInt16, _ route: String, headers: String = "") async throws -> String {
    let endpoint = try #require(NWEndpoint.Port(rawValue: port))
    let connection = NetworkConnection(to: .hostPort(host: .ipv4(.loopback), port: endpoint)) { TCP() }
    let request =
        "\(route) HTTP/1.1\r\nHost: 127.0.0.1:8789\r\nOrigin: \(ViewerOrigin.local)\r\n\(headers)\r\n"
    try await connection.send(Data(request.utf8))
    var data = Data()
    while data.count < 200_000 {
        let part = try await connection.receive(atMost: 32768)
        data.append(part.content)
        if part.metadata.endOfStream || part.content.isEmpty { break }
    }
    return String(decoding: data, as: UTF8.self)
}

@Test @MainActor func remoteViewerServesOnlyApprovedBrowsersAndRevokesImmediately() async throws {
    let library = try sampleLibrary()
    let remote = library.remote
    #expect(remote.origin == nil && !remote.showNames)
    remote.start(library, port: 0)
    defer { remote.stop() }
    let port = try await waitForViewer(remote)
    for route in ["/", "/viewer.js", "/viewer.css"] {
        let page = try await fetchViewer(port, "GET " + route)
        #expect(page.hasPrefix("HTTP/1.1 200"))
        #expect(page.contains("Cache-Control: no-store") && page.contains("frame-ancestors 'none'"))
        #expect(!page.contains(library.torrents[0].name))
    }
    let unauthenticated = try await fetchViewer(port, "POST /status")
    #expect(unauthenticated.hasPrefix("HTTP/1.1 403"))
    remote.access.invite(at: .now)
    let code = try #require(remote.access.invitation?.code)
    let invited = try await fetchViewer(port, "POST /pair", headers: "X-Pair-Code: \(code)\r\n")
    let body = try #require(invited.components(separatedBy: "\r\n\r\n").last)
    let ticket = try JSONDecoder().decode([String: String].self, from: Data(body.utf8))
    let browser = try #require(remote.access.pending)
    #expect(ticket["match"] == browser.match && ticket["key"] == browser.key)
    let auth = "Authorization: Bearer \(browser.key)\r\n"
    let pending = try await fetchViewer(port, "POST /status", headers: auth)
    #expect(pending.hasPrefix("HTTP/1.1 202") && !pending.contains("rows"))
    remote.access.approve(browser.id, at: .now)
    let hidden = try await fetchViewer(port, "POST /status", headers: auth)
    #expect(hidden.contains("Transfer 1") && !hidden.contains("Fedora"))
    remote.showNames = true
    let visible = try await fetchViewer(port, "POST /status", headers: auth)
    #expect(visible.contains("Fedora") && !visible.contains("magnetUri"))
    let invalid = try await fetchViewer(port, "POST /pause", headers: auth)
    #expect(invalid.hasPrefix("HTTP/1.1 404"))
    remote.access.revoke(browser.id)
    let revoked = try await fetchViewer(port, "POST /status", headers: auth)
    #expect(revoked.hasPrefix("HTTP/1.1 403") && !revoked.contains("Fedora"))
    remote.stop()
    #expect(!remote.showNames && !remote.ready && remote.access.viewers.isEmpty)
}

@Test @MainActor func remoteBusyPortFailsClosedAndCanBeReusedAfterStop() async throws {
    let library = try sampleLibrary()
    let other = try sampleLibrary()
    let first = library.remote
    let second = other.remote
    defer {
        first.stop()
        second.stop()
    }
    first.start(library, port: 0)
    let port = try await waitForViewer(first)
    second.start(other, port: port)
    for _ in 0..<100 where second.failure == nil {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(second.failure != nil && !second.ready && second.origin == nil)
    first.access.invite(at: .now)
    first.stop()
    #expect(first.access.invitation == nil)
    try await Task.sleep(for: .milliseconds(150))
    second.start(other, port: port)
    let reopened = try await waitForViewer(second)
    #expect(reopened == port && second.failure == nil)
}

@Test @MainActor func remoteControlsRequireExplicitRoleAndOneUseBrowserButtons() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(profile: root, localOnly: true)
    await library.connect()
    let remote = library.remote
    remote.start(library, port: 0)
    defer { remote.stop() }
    let port = try await waitForViewer(remote)
    func pair(_ role: RemoteAccess.Role) throws -> RemoteAccess.Browser {
        remote.access.invite(at: .now)
        let code = try #require(remote.access.invitation?.code)
        let request = remote.access.request(code: code, label: "Test phone", at: .now)
        let item = try #require(request)
        remote.access.approve(item.id, role: role, at: .now)
        return item
    }
    let phone = try pair(.viewer)
    let other = try pair(.controller)
    func request(_ browser: RemoteAccess.Browser, action: String? = nil) async throws -> String {
        let header = "Authorization: Bearer \(browser.key)\r\n"
        if let action {
            return try await fetchViewer(
                port, "POST /control", headers: header + "X-Tideport-Action: \(action)\r\n")
        }
        return try await fetchViewer(port, "POST /status", headers: header)
    }
    func token() async throws -> String {
        let result = try await request(phone)
        let body = try #require(result.components(separatedBy: "\r\n\r\n").last)
        let value = try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        return try #require((value?["limits"] as? [String: Any])?["token"] as? String)
    }
    let view = try await request(phone)
    #expect(!view.contains("token"))
    #expect(try await request(phone, action: "limits").hasPrefix("HTTP/1.1 403"))
    remote.access.setRole(.controller, for: phone.id, at: .now)
    let first = try await token()
    #expect(try await request(other, action: first).hasPrefix("HTTP/1.1 409"))
    #expect(try await request(phone, action: first).hasPrefix("HTTP/1.1 200"))
    #expect(try await request(phone, action: first).hasPrefix("HTTP/1.1 409"))
    #expect(library.alternate && remote.history.count == 1)
    #expect(remote.history.first?.browser == "Test phone")
    let second = try await token()
    remote.access.setRole(.viewer, for: phone.id, at: .now)
    #expect(try await request(phone, action: second).hasPrefix("HTTP/1.1 403"))
    remote.access.setRole(.controller, for: phone.id, at: .now)
    #expect(try await request(phone, action: second).hasPrefix("HTTP/1.1 409"))
    let third = try await token()
    remote.access.revokeAll()
    #expect(try await request(phone, action: third).hasPrefix("HTTP/1.1 403"))
    #expect(library.alternate && remote.history.count == 1)
    remote.clearHistory()
    #expect(remote.history.isEmpty)
    await library.shutdown()
}

@Test @MainActor func remoteButtonsCoverEntireLibraryWithoutDisclosingIdentifiers() throws {
    let library = try sampleLibrary(extraDownloads: 120)
    for index in library.torrents.indices {
        library.torrents[index].remoteTarget = RemoteTarget(id: library.torrents[index].id, paused: false)
    }
    let controls = RemoteCommands()
    let data = RemoteSnapshot(library, showNames: false, controls: controls)
    #expect(data.rows.count == 100 && data.pauseAll?.count == 124)
    #expect(data.resumeAll == nil)
    let json = String(decoding: try JSONEncoder().encode(data), as: UTF8.self)
    #expect(!json.contains(library.torrents[0].id) && !json.contains("Fedora"))
    let token = try #require(data.pauseAll?.token)
    #expect(controls.take(token, at: .now + .seconds(31)) == nil)
    library.network = .confirm("lo0")
    let blocked = RemoteSnapshot(library, showNames: true, controls: controls)
    #expect(blocked.pauseAll == nil && blocked.limits == nil && blocked.rows.allSatisfy { $0.button == nil })
}

@Test @MainActor func remoteButtonFollowsTransferAcrossReorderingAndExpiresWithGrant() throws {
    let library = try sampleLibrary()
    for index in library.torrents.indices {
        let id = library.torrents[index].id
        library.torrents[index].remoteTarget = RemoteTarget(id: id, paused: false)
    }
    let expected = try #require(library.torrents.first?.remoteTarget)
    let controls = RemoteCommands()
    let data = RemoteSnapshot(library, showNames: false, controls: controls)
    let token = try #require(data.rows[0].button?.token)
    library.torrents.swapAt(0, 1)
    let reordered = RemoteSnapshot(library, showNames: true, controls: controls)
    #expect(reordered.rows[1].button?.token == token)
    #expect(controls.take(token, at: .now)?.action == .pause([expected]))
    let fresh = RemoteSnapshot(library, showNames: true, controls: controls)
    let bulk = try #require(fresh.pauseAll?.token)
    controls.invalidate()
    #expect(controls.take(bulk, at: .now) == nil)
}
