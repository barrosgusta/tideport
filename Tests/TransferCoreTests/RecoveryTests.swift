// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Testing

@testable import TransferCore

private func newProfile() -> URL {
    FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
}

private func addMagnet(_ engine: Engine, root: URL, digit: String = "a", start: Bool = false) async throws
    -> String
{
    var input = Addition(preferences: await engine.preferences)
    input.source = "magnet:?xt=urn:btih:" + String(repeating: digit, count: 40)
    input.name = "Fixture " + digit
    input.destination = root.path
    input.start = start
    return try await engine.add(input)
}

@Test func recoveryIsIndependentAndPreservesOriginals() async throws {
    let root = newProfile()
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let damaged = try await addMagnet(engine, root: root)
    let healthy = try await addMagnet(engine, root: root, digit: "b")
    try await engine.category("Keep", folder: "")
    #expect(await engine.stop() == nil)
    let index = root.appending(path: "Library.json")
    let corrupt = Data("damaged".utf8)
    try corrupt.write(to: index)
    let file = root.appending(path: "Resume/\(damaged).fastresume")
    try corrupt.write(to: file)
    try await engine.start(profile: root)
    let snapshot = try await engine.synchronize()
    #expect(snapshot.rows?.map(\.id) == [healthy])
    #expect(snapshot.categories == ["Keep"] && snapshot.restoredIndex)
    #expect(snapshot.recovery.first?.hasBackup == true && snapshot.recovery.first?.id == damaged)
    await #expect(throws: EngineFailure.self) { try await engine.retryRecovery(damaged) }
    #expect(try Data(contentsOf: file) == corrupt)
    try await engine.retryRecovery(damaged, backup: true)
    let fixed = try await engine.synchronize()
    #expect(fixed.rows?.count == 2 && fixed.recovery.isEmpty)
    #expect(fixed.rows?.first(where: { $0.id == damaged })?.stopped == true)
    let saved = try FileManager.default.contentsOfDirectory(
        at: root.appending(path: "Damaged"), includingPropertiesForKeys: nil)
    #expect(saved.count == 2)
    for url in saved { #expect(try Data(contentsOf: url) == corrupt) }
    await engine.stop()
    try await engine.start(profile: root)
    let reopened = try await engine.synchronize()
    #expect(!reopened.restoredIndex && reopened.rows?.count == 2 && reopened.recovery.isEmpty)
    await engine.stop()
}

@Test func wrongResumeIdentityNeverReplacesAnotherTransfer() async throws {
    let root = newProfile()
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let a = try await addMagnet(engine, root: root)
    let b = try await addMagnet(engine, root: root, digit: "c")
    await engine.stop()
    let wrong = try Data(contentsOf: root.appending(path: "Resume/\(b).fastresume"))
    try wrong.write(to: root.appending(path: "Resume/\(a).fastresume"))
    try await engine.start(profile: root)
    let result = try await engine.synchronize()
    #expect(result.rows?.map(\.id) == [b])
    #expect(result.recovery.first?.id == a)
    await engine.stop()
}

@Test func repairFromOriginalFile() async throws {
    let root = newProfile()
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let file = root.appending(path: "test.torrent")
    let fixture =
        "d4:infod6:lengthi5e4:name9:Demo1.txt12:piece lengthi16384e6:pieces20:012345678901234567897:privatei1eee"
    try Data(fixture.utf8).write(to: file)
    var draft = Addition(preferences: await engine.preferences, url: file)
    draft.metadata = try await engine.parse(file)
    draft.destination = root.path
    draft.start = false
    let id = try await engine.add(draft)
    await engine.stop()
    let resume = root.appending(path: "Resume/\(id).fastresume")
    for url in [resume, resume.appendingPathExtension("backup")] {
        try FileManager.default.removeItem(at: url)
    }
    try await engine.start(profile: root)
    let broken = try await engine.synchronize()
    #expect(broken.recovery.first?.hasBackup == false)
    let unrelated = root.appending(path: "other.torrent")
    try Data(fixture.replacingOccurrences(of: "Demo1", with: "Other").utf8).write(to: unrelated)
    await #expect(throws: EngineFailure.self) { try await engine.repair(id, from: unrelated) }
    try await engine.repair(id, from: file)
    let fixed = try await engine.synchronize()
    #expect(fixed.recovery.isEmpty && fixed.rows?.first?.stopped == true)
    await engine.stop()
}

@Test func unreadableIndexesStayIntact() async throws {
    let root = newProfile()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let bytes = Data("unreadable".utf8)
    let index = root.appending(path: "Library.json")
    let backup = root.appending(path: "Library.backup.json")
    for file in [index, backup] { try bytes.write(to: file) }
    let engine = Engine(localOnly: true)
    await #expect(throws: EngineFailure.self) { try await engine.start(profile: root) }
    #expect(try Data(contentsOf: index) == bytes)
    #expect(try Data(contentsOf: backup) == bytes)
}

@Test func batteryAndManualHoldsSurviveRelaunch() async throws {
    let root = newProfile()
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    var prefs = await engine.preferences
    prefs.options.onBattery = true
    try await engine.update(prefs)
    let auto = try await addMagnet(engine, root: root, start: true)
    let manual = try await addMagnet(engine, root: root, digit: "b", start: true)
    let stopped = try await addMagnet(engine, root: root, digit: "c")
    await engine.powerChanged(onBattery: true)
    let power = try await engine.synchronize()
    #expect(power.holds == [auto: "On battery", manual: "On battery"])
    try await engine.perform(.stop, ids: [manual])
    #expect(await engine.stop() == nil)
    try await engine.start(profile: root, onBattery: true)
    #expect(try await engine.synchronize().holds == [auto: "On battery"])
    await engine.powerChanged(onBattery: false)
    let free = try await engine.synchronize()
    #expect(free.holds.isEmpty)
    let final = try await engine.synchronize(reset: true)
    #expect(final.rows?.first(where: { $0.id == auto })?.stopped == false)
    #expect(final.rows?.first(where: { $0.id == manual })?.stopped == true)
    #expect(final.rows?.first(where: { $0.id == stopped })?.stopped == true)
    await engine.stop()
}

extension Engine {
    fileprivate func simulate(_ available: Int64) throws -> [String: String] {
        try protectStorage(free: { _ in available })
        return profile.transfers.compactMapValues(\.automaticHold)
    }
}

@Test func spaceGuardUsesHysteresisAndRechecksPower() async throws {
    let root = newProfile()
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    var prefs = await engine.preferences
    prefs.options.onBattery = true
    try await engine.update(prefs)
    let id = try await addMagnet(engine, root: root, start: true)
    _ = try await addMagnet(engine, root: root, digit: "b")
    _ = try await engine.synchronize()
    #expect(try await engine.simulate(1) == [id: "Low disk space"])
    #expect(try await engine.simulate(530 * 1_048_576) == [id: "Low disk space"])
    await engine.powerChanged(onBattery: true)
    #expect(try await engine.simulate(2_000_000_000) == [id: "On battery"])
    await engine.powerChanged(onBattery: false)
    #expect(try await engine.simulate(2_000_000_000).isEmpty)
    await engine.stop()
}

@Test func schedulingAcrossMidnightAndWeekBoundaries() throws {
    var schedule = SpeedSchedule()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    func active(_ day: Int, _ hour: Int) -> Bool? {
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
        return schedule.active(at: date, calendar: calendar)
    }
    #expect(active(19, 9) == nil)
    schedule.enabled = true
    schedule.weekdays = [7]
    #expect(active(19, 9) == true && active(19, 18) == false)
    schedule.start = 22 * 60
    schedule.end = 6 * 60
    #expect(active(19, 21) == false && active(19, 22) == true)
    #expect(active(20, 5) == true && active(20, 6) == false)
    #expect(active(20, 22) == false)
    schedule.end = schedule.start
    #expect(!schedule.valid)
}

@Test func legacyLibraryUsesSafeDefaults() throws {
    let data = try JSONEncoder().encode(Profile())
    let decoded = try JSONDecoder().decode(Profile.self, from: data)
    #expect(!decoded.preferences.options.notifications)
    #expect(!decoded.preferences.options.onBattery)
    #expect(!decoded.preferences.options.schedule.enabled)
}

@Test func missingExternalDriveIsHeldBeforeRestore() async throws {
    let root = newProfile()
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let id = try await addMagnet(engine, root: root, start: true)
    await engine.stop()
    var fixture = try LibraryFiles.load(root).profile
    let drive = "/Volumes/Test-\(UUID().uuidString)"
    fixture.transfers[id]?.destination = drive + "/Incoming"
    fixture.transfers[id]?.volumeIDs = [drive: "expected"]
    try JSONEncoder().encode(fixture).write(to: root.appending(path: "Library.json"), options: .atomic)
    try await engine.start(profile: root)
    let snapshot = try await engine.synchronize()
    #expect(snapshot.recovery.first?.waitingForDrive == true)
    #expect(snapshot.rows?.isEmpty == true)
    try await engine.restoreMounted()
    #expect(try await engine.synchronize().recovery.count == 1)
    #expect(!FileManager.default.fileExists(atPath: drive))
    await engine.stop()
}

@Test func scheduleAppliesAtBoundaryAndRespectsManualOverride() async throws {
    let root = newProfile()
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    var prefs = await engine.preferences
    prefs.options.schedule.enabled = true
    try await engine.update(prefs)
    let nine = try #require(Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now))
    let ten = try #require(Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: .now))
    let evening = try #require(Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: .now))
    try await engine.applySchedule(at: nine)
    #expect(await engine.profile.alternate)
    try await engine.toggleLimits()
    try await engine.applySchedule(at: ten)
    #expect(await engine.profile.alternate == false)
    try await engine.applySchedule(at: evening)
    try await engine.applySchedule(at: nine)
    #expect(await engine.profile.alternate)
    await engine.stop()
}
