// SPDX-License-Identifier: GPL-2.0-or-later
import Darwin
import Foundation
import Synchronization
import Testing

@testable import TransferCore

@Test func interfaceInventoryAndLegacyDefault() throws {
    let names = NetworkDevice.available().map(\.name)
    #expect(names.contains("lo0"))
    #expect(Set(names).count == names.count)
    let data = try JSONEncoder().encode(Preferences.defaults)
    #expect(!String(decoding: data, as: UTF8.self).contains("networkInterface"))
    #expect(try JSONDecoder().decode(Preferences.self, from: data).networkInterface == nil)
}

@Test func tunnelReassignmentRequiresConfirmation() {
    let name = "utun8"
    let vpn = NetworkDevice(name: name, index: 7, tunnel: true)
    let replacement = NetworkDevice(name: name, index: 12, tunnel: true)
    let other = NetworkDevice(name: "en0", index: 8, tunnel: false)
    var binding = NetworkBinding()
    binding.check(name, devices: [vpn, other], startup: true)
    #expect(binding.status == .confirm(name))
    binding.check(name, devices: [vpn], confirm: true)
    #expect(binding.status == .bound(name))
    binding.check(name, devices: [replacement, other])
    #expect(binding.status == .confirm(name))
    binding.check(name, devices: [other])
    #expect(binding.status == .unavailable(name))
    binding.check(name, devices: [vpn])
    #expect(binding.status == .confirm(name))
    binding.check(nil, devices: [])
    #expect(binding.status == .automatic)
}

// Probe the actual old TCP listener in addition to checking libtorrent's reported port.
private func acceptsLoopback(_ port: Int) throws -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw EngineFailure.rejected("Cannot open loopback test socket.") }
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(port).bigEndian
    address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
    return withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
        }
    }
}

@Test func disconnectedStartupAndRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let loopback = try #require(NetworkDevice.available().first { $0.name == "lo0" })
    let devices = Mutex([loopback])
    let engine = Engine(testDevices: { devices.withLock { $0 } })
    try await engine.start(profile: root)
    var preferences = await engine.preferences
    preferences.networkInterface = "lo0,0.0.0.0"
    await #expect(throws: EngineFailure.self) { try await engine.update(preferences) }
    #expect(await engine.preferences.networkInterface == nil)
    preferences.networkInterface = "lo0"
    preferences.rssProcessingEnabled = true
    try await engine.update(preferences)
    #expect(try await engine.synchronize().network == .bound("lo0"))
    let oldPort = await engine.port
    try #require(oldPort > 0)
    #expect(try acceptsLoopback(oldPort))
    let server = try LoopbackTracker(body: Data("<rss><channel/></rss>".utf8))
    defer { server.stop() }
    let url = try #require(try await server.announce().removingPercentEncoding)
    try await engine.feed(.subscribe, url: url)
    _ = await engine.subscriptions()
    #expect(await engine.lastFetched.isEmpty)
    await #expect(throws: EngineFailure.self) { try await engine.fetch(url, limit: 4096) }

    devices.withLock { $0 = [] }
    #expect(try await engine.synchronize().network == .unavailable("lo0"))
    #expect(await engine.port == 0)
    #expect(try !acceptsLoopback(oldPort))
    try await engine.toggleLimits()
    #expect(await engine.port == 0)
    #expect(await engine.stop() == nil)
    try await engine.start(profile: root)
    #expect(try await engine.synchronize().network == .unavailable("lo0"))
    #expect(await engine.port == 0)
    let magnet = "magnet:?xt=urn:btih:" + String(repeating: "b", count: 40)
    await #expect(throws: EngineFailure.self) {
        try await engine.preview(source: magnet, timeout: .seconds(1))
    }
    devices.withLock { $0 = [loopback] }
    #expect(try await engine.synchronize().network == .confirm("lo0"))
    #expect(await engine.port == 0)
    await #expect(throws: EngineFailure.self) { try await engine.confirmInterface("en0") }
    devices.withLock { $0 = [NetworkDevice(name: "lo0", index: loopback.index + 1, tunnel: true)] }
    await #expect(throws: EngineFailure.self) { try await engine.confirmInterface("lo0") }
    #expect(await engine.port == 0)
    devices.withLock { $0 = [loopback] }
    #expect(try await engine.synchronize().network == .confirm("lo0"))
    try await engine.confirmInterface("lo0")
    #expect(try await engine.synchronize().network == .bound("lo0"))
    #expect(await engine.port > 0)
    preferences.networkInterface = nil
    try await engine.update(preferences)
    #expect(try await engine.synchronize().network == .automatic)
    #expect(try await engine.fetch(url, limit: 4096).count > 0)
    #expect(await engine.stop() == nil)
}

@Test(.timeLimit(.minutes(1))) func switchingInterfaceCancelsAnOutstandingRequest() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let server = try LoopbackTracker(body: Data("sample".utf8), responseDelay: 5)
    defer { server.stop() }
    let url = try #require(try await server.announce().removingPercentEncoding)
    let request = Task { try await engine.fetch(url, limit: 128) }
    defer { request.cancel() }
    for _ in 0..<100 {
        if await !engine.requests.isEmpty { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    try #require(await !engine.requests.isEmpty)
    var prefs = await engine.preferences
    prefs.networkInterface = "lo0"
    try await engine.update(prefs)
    await #expect(throws: (any Error).self) { try await request.value }
    #expect(await engine.requests.isEmpty)
    #expect(await engine.stop() == nil)
}

@Test func bindingMustSurviveLibraryRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let backup = root.appending(path: "Library.backup.json")
    try fm.removeItem(at: backup)
    try fm.createDirectory(at: backup, withIntermediateDirectories: false)
    var prefs = await engine.preferences
    prefs.networkInterface = "lo0"
    await #expect(throws: (any Error).self) { try await engine.update(prefs) }
    #expect(await engine.preferences.networkInterface == nil)
    try fm.removeItem(at: backup)
    try await engine.update(prefs)
    #expect(await engine.stop() == nil)
    try Data("damaged".utf8).write(to: root.appending(path: "Library.json"))
    let restarted = Engine(testDevices: { [] })
    try await restarted.start(profile: root)
    let recovered = try await restarted.synchronize()
    #expect(recovered.restoredIndex && recovered.network == .unavailable("lo0"))
    #expect(await restarted.port == 0)
    #expect(await restarted.stop() == nil)
}
