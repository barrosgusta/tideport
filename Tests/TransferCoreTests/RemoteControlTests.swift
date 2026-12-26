// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Synchronization
import Testing

@testable import TransferCore

private func add(_ engine: Engine, _ root: URL, _ digit: String, start: Bool = true) async throws -> String {
    var input = Addition(preferences: await engine.preferences)
    input.source = "magnet:?xt=urn:btih:" + String(repeating: digit, count: 40)
    input.destination = root.path
    input.start = start
    return try await engine.add(input)
}

private func target(_ engine: Engine, _ id: String, stopped: Bool) async throws -> RemoteTarget {
    for _ in 0..<50 {
        let rows = try await engine.synchronize(reset: true).rows ?? []
        if let row = rows.first(where: { $0.id == id }), row.stopped == stopped,
            let target = row.remoteTarget
        {
            return target
        }
        try await Task.sleep(for: .milliseconds(50))
    }
    throw EngineFailure.rejected("Transfer did not reach expected state.")
}

@Test func remoteActionsPreserveManualStopsAndRejectReplacedTargets() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let a = try await add(engine, root, "a")
    let b = try await add(engine, root, "b")
    let c = try await add(engine, root, "c", start: false)
    let running = try await target(engine, a, stopped: false)
    let next = try await target(engine, b, stopped: false)
    let manual = try await target(engine, c, stopped: true)
    func execute(_ action: RemoteAction) async throws -> Int {
        try await engine.control(action, onBattery: false) { true }.changed
    }
    #expect(try await execute(.pause([running, next, manual])) == 2)
    #expect(try await execute(.pause([running])) == 0)
    let one = try await target(engine, a, stopped: true)
    let two = try await target(engine, b, stopped: true)
    #expect(one.paused && two.paused && !manual.paused)
    try await engine.perform(.stop, ids: [b])
    #expect(try await execute(.resume([one, two, manual])) == 1)
    #expect(await engine.profile.transfers[b]?.manuallyStopped == true)
    #expect(await engine.profile.transfers[c]?.manuallyStopped == true)
    let runningAgain = try await target(engine, a, stopped: false)
    #expect(try await execute(.pause([running])) == 0)
    #expect(try await execute(.pause([runningAgain])) == 1)
    let old = try await target(engine, a, stopped: true)
    try await engine.perform(.remove(deleteFiles: false), ids: [a])
    #expect(try await add(engine, root, "a", start: false) == a)
    _ = try await target(engine, a, stopped: true)
    #expect(try await execute(.resume([old])) == 0)
    #expect(await engine.stop() == nil)
}

@Test func remoteControlsRecheckNetworkPowerSchedulesAndDiskBeforeChanges() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let loopback = try #require(NetworkDevice.available().first { $0.name == "lo0" })
    let devices = Mutex([loopback])
    let engine = Engine(testDevices: { devices.withLock { $0 } })
    try await engine.start(profile: root)
    var prefs = await engine.preferences
    prefs.networkInterface = "lo0"
    prefs.options.onBattery = true
    try await engine.update(prefs)
    let id = try await add(engine, root, "a")
    let active = try await target(engine, id, stopped: false)
    func execute(_ action: RemoteAction, battery: Bool = false) async throws -> RemoteResult {
        try await engine.control(action, onBattery: battery) { true }
    }
    let denied = try await engine.control(.pause([active]), onBattery: false) { false }
    #expect(denied.changed == 0)
    #expect(try await execute(.pause([active])).changed == 1)
    let stopped = try await target(engine, id, stopped: true)
    let resume = RemoteAction.resume([stopped])
    #expect(try await execute(resume, battery: true).message == "On battery")
    prefs.options.reserveMiB = 4_000_000
    try await engine.update(prefs)
    #expect(try await execute(resume).message == "Low disk space")
    prefs.options.reserveMiB = 0
    var schedule = SpeedSchedule()
    schedule.enabled = true
    let weekday = Calendar.current.component(.weekday, from: .now)
    schedule.weekdays = [(weekday + 2) % 7 + 1]
    prefs.options.schedule = schedule
    try await engine.update(prefs)
    try await engine.perform(.schedule(schedule), ids: [id])
    #expect(try await execute(resume).message == "Outside schedule")
    #expect(try await execute(.limits(true)).changed == 0)
    try await engine.perform(.schedule(SpeedSchedule()), ids: [id])
    prefs.options.schedule.enabled = false
    try await engine.update(prefs)
    devices.withLock { $0 = [] }
    #expect(try await execute(resume).changed == 0)
    #expect(try await execute(.limits(true)).changed == 0)
    devices.withLock { $0 = [loopback] }
    #expect(try await execute(resume).changed == 0)
    #expect(await engine.binding.status == .confirm("lo0"))
    try await engine.confirmInterface("lo0")
    #expect(try await execute(.limits(true)).changed == 1)
    #expect(try await execute(.limits(true)).changed == 0)
    #expect(try await execute(.limits(false)).changed == 1)
    #expect(await engine.stop() == nil)
    try await engine.start(profile: root)
    let restored = try await target(engine, id, stopped: true)
    #expect(!restored.paused)
    #expect(await engine.stop() == nil)
}
