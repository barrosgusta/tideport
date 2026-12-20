// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Synchronization
import Testing

@testable import TransferCore

private func waitFor(_ engine: Engine, matching predicate: (Torrent) -> Bool) async throws -> Torrent {
    var latest: Torrent?
    for _ in 0..<180 {
        if let row = try await engine.synchronize().rows?.first { latest = row }
        if let latest, predicate(latest) { return latest }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw EngineFailure.rejected("Transfer timed out at \(latest?.state ?? "missing") \(latest?.error ?? "")")
}

@Test(.timeLimit(.minutes(2))) func magnetTransferAndRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let seed = root.appending(path: "Seed")
    let destination = root.appending(path: "Received")
    let incoming = root.appending(path: "Incomplete")
    let library = root.appending(path: "Receiver")
    let file = root.appending(path: "sample.torrent")
    let fm = FileManager.default
    try fm.createDirectory(at: seed, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let bytes = Data((0..<262144).map { UInt8(truncatingIfNeeded: $0) })
    let content = seed.appending(path: "Sample.bin")
    try bytes.write(to: content)
    let torrent = try await Engine.create(
        source: content, format: "hybrid", trackers: [], comment: "", isPrivate: false
    ) { _ in }
    try torrent.write(to: file)
    let sender = Engine(localOnly: true)
    let receiver = Engine(localOnly: true)
    do {
        try await sender.start(profile: root.appending(path: "Seeder"))
        try await receiver.start(profile: library)
        var original = Addition(preferences: await sender.preferences, url: file)
        original.metadata = try await sender.parse(file)
        original.destination = seed.path
        let id = try await sender.add(original)
        let seeding = try await waitFor(sender) { $0.status == "Seeding" }
        let port = await sender.port
        #expect(port > 0)
        let tracker = try LoopbackTracker(seederPort: port)
        defer { tracker.stop() }
        let link = try await seeding.magnetUri + "&tr=" + tracker.announce()
        let preview = try await receiver.preview(source: link, timeout: .seconds(25))
        #expect(preview.info.length == bytes.count)
        #expect(preview.info.files.map(\.path) == ["Sample.bin"])
        #expect(try await receiver.synchronize().rows?.isEmpty == true)
        #expect(!fm.fileExists(atPath: destination.path))
        var preferences = await receiver.preferences
        preferences.tempPathEnabled = true
        preferences.tempPath = incoming.path
        try await receiver.update(preferences)
        var draft = Addition(preferences: preferences)
        draft.source = link
        draft.metadata = preview
        draft.destination = destination.path
        draft.sequential = true
        draft.tags = "Test"
        #expect(draft.duplicate(in: [seeding])?.id == id)
        let key = try await receiver.add(draft)
        #expect(key == id)
        try await receiver.perform(.peer("127.0.0.1:\(port)"), ids: [id])
        let output = destination.appending(path: "Sample.bin")
        let row = try await waitFor(receiver) { $0.complete && fm.fileExists(atPath: output.path) }
        #expect(row.seqDl && row.tags == "Test")
        #expect((row.completedOn ?? 0) > 0)
        #expect(try Data(contentsOf: output) == bytes)
        #expect(!fm.fileExists(atPath: incoming.appending(path: "Sample.bin").path))
        #expect(try await receiver.files(key).first?.progress == 1)
        #expect(try await receiver.pieces(key).0.allSatisfy { $0 == 2 })
        try await receiver.perform(.stop, ids: [id])
        _ = try await waitFor(receiver) { $0.stopped }
        await sender.stop()
        tracker.stop()
        await receiver.stop()
        let restarted = Engine(localOnly: true)
        try await restarted.start(profile: library)
        let restored = try await waitFor(restarted) { $0.stopped && $0.complete }
        #expect(restored.tags == "Test" && restored.hash == id)
        #expect(restored.completedOn == row.completedOn)
        try await restarted.perform(.start, ids: [id])
        _ = try await waitFor(restarted) { $0.status == "Seeding" }
        try await restarted.perform(.remove(deleteFiles: false), ids: [id])
        #expect(try await restarted.synchronize().rows?.isEmpty == true)
        await restarted.stop()
        #expect(try Data(contentsOf: output) == bytes)
    } catch {
        await sender.stop()
        await receiver.stop()
        throw error
    }
}

@Test(arguments: ["v1", "v2", "hybrid"]) func selectiveDownload(format: String) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let folder = root.appending(path: "Files")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["One", "Two", "Three"] {
        try Data(repeating: 9, count: 36000).write(to: folder.appending(path: name))
    }
    let data = try await Engine.create(
        source: folder, format: format, trackers: [], comment: "", isPrivate: false
    ) { _ in }
    let file = root.appending(path: "Test.torrent")
    try data.write(to: file)
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let parsed = try await engine.parse(file)
    #expect(parsed.info.files.count == 3)
    #expect(parsed.info.length == 108000)
    var draft = Addition(preferences: await engine.preferences, url: file)
    draft.destination = root.appending(path: "Output").path
    draft.metadata = parsed
    draft.skipped = [1, 2]
    draft.start = false
    #expect(draft.selectedSize == 36000 && draft.valid)
    let id = try await engine.add(draft)
    let files = try await engine.files(id)
    #expect(files.map(\.priority) == [1, 0, 0])
    #expect(files.map(\.name) == parsed.info.files.map(\.path))
    draft.metadata = try await engine.parse(file)
    await #expect(throws: EngineFailure.self) { try await engine.add(draft) }
    try await engine.perform(.priority(try #require(files.last?.index), 6), ids: [id])
    try await engine.perform(.rename("Selected"), ids: [id])
    _ = try await waitFor(engine) { $0.name == "Selected" && $0.stopped }
    await engine.stop()
    try await engine.start(profile: root)
    #expect(try await engine.files(id).map(\.priority) == [1, 0, 6])
    #expect(try await engine.synchronize().rows?.count == 1)
    await engine.stop()
}

@Test func cancelledMagnetDoesNotAdd() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let uri = "magnet:?xt=urn:btih:" + String(repeating: "1", count: 40)
    await #expect(throws: EngineFailure.self) {
        try await engine.preview(source: uri, timeout: .milliseconds(20))
    }
    #expect(try await engine.synchronize(reset: true).rows?.isEmpty == true)
    var draft = Addition(preferences: await engine.preferences)
    draft.source = uri
    draft.destination = root.path
    draft.start = false
    let key = try await engine.add(draft)
    #expect(key == String(repeating: "1", count: 40))
    await engine.stop()
    try await engine.start(profile: root)
    #expect(try await engine.synchronize().rows?.first?.stopped == true)
    await engine.stop()
}

@Test(.timeLimit(.minutes(1))) func partialRecoveryAndConflictingMove() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    let seed = root.appending(path: "Seed")
    let receiving = root.appending(path: "Receiving")
    let conflict = root.appending(path: "Occupied")
    for url in [seed, receiving, conflict] {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: root) }
    let payload = Data(repeating: 53, count: 524288)
    let input = seed.appending(path: "Fixture.bin")
    let output = receiving.appending(path: "Fixture.bin")
    let occupied = conflict.appending(path: "Fixture.bin")
    let file = root.appending(path: "Fixture.torrent")
    try payload.write(to: input)
    try payload.prefix(262144).write(to: output)
    let previous = Data("existing content".utf8)
    try previous.write(to: occupied)
    let metadata = try await Engine.create(
        source: input, format: "v1", trackers: [], comment: "", isPrivate: false
    ) { _ in }
    try metadata.write(to: file)
    let sender = Engine(localOnly: true)
    let receiver = Engine(localOnly: true)
    let library = root.appending(path: "Receiver")
    try await sender.start(profile: root.appending(path: "Sender"))
    try await receiver.start(profile: library)
    var draft = Addition(preferences: await sender.preferences, url: file)
    draft.metadata = try await sender.parse(file)
    draft.destination = seed.path
    let id = try await sender.add(draft)
    _ = try await waitFor(sender) { $0.status == "Seeding" }
    draft.metadata = try await receiver.parse(file)
    draft.destination = receiving.path
    try await receiver.add(draft)
    let partial = try await waitFor(receiver) {
        $0.progress > 0 && $0.progress < 1 && $0.status != "Checking"
    }
    #expect(partial.progress == 0.5)
    #expect(await receiver.stop() == nil)
    try await receiver.start(profile: library)
    let restored = try await waitFor(receiver) { $0.progress == 0.5 && $0.status != "Checking" }
    #expect(restored.hash == id)
    try await receiver.perform(.peer("127.0.0.1:\(await sender.port)"), ids: [id])
    _ = try await waitFor(receiver) { $0.complete }
    try await receiver.perform(.move(conflict.path), ids: [id])
    let blocked = try await waitFor(receiver) { $0.failed }
    #expect(blocked.savePath == receiving.path)
    #expect(try Data(contentsOf: occupied) == previous)
    #expect(try Data(contentsOf: output) == payload)
    #expect(await receiver.stop() == nil)
    await sender.stop()
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func completionRuleWaitsForMoveAndPreservesExistingFile(conflict: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let original = root.appending(path: "Source")
    let received = root.appending(path: "Downloads")
    let archive = root.appending(path: "Archive")
    let fm = FileManager.default
    for directory in [original, received, archive] {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: root) }
    let bytes = Data(repeating: 72, count: 262144)
    let name = "fixture.bin"
    let source = original.appending(path: name)
    let final = archive.appending(path: name)
    let file = root.appending(path: "sample.torrent")
    try bytes.write(to: source)
    let existing = Data("preserve me".utf8)
    if conflict { try existing.write(to: final) }
    let data = try await Engine.create(
        source: source, format: "hybrid", trackers: [], comment: "", isPrivate: false
    ) { _ in }
    try data.write(to: file)
    let sender = Engine(localOnly: true)
    let receiver = Engine(localOnly: true)
    let profile = root.appending(path: "Receiver")
    try await sender.start(profile: root.appending(path: "Sender"))
    try await receiver.start(profile: profile)
    var draft = Addition(preferences: await sender.preferences, url: file)
    draft.metadata = try await sender.parse(file)
    draft.destination = original.path
    let key = try await sender.add(draft)
    _ = try await waitFor(sender) { $0.status == "Seeding" }
    var prefs = await receiver.preferences
    prefs.tempPathEnabled = true
    prefs.tempPath = root.appending(path: "Incomplete").path
    prefs.savePath = received.path
    var download = Addition(preferences: prefs, url: file)
    download.metadata = try await receiver.parse(file)
    download.completion.folder = archive.path
    download.completion.reveal = true
    download.completion.notify = true
    try await receiver.add(download)
    var automation = Automation()
    automation.paused = true
    try await receiver.setAutomation(automation)
    try await receiver.perform(.peer("127.0.0.1:\(await sender.port)"), ids: [key])
    let local = received.appending(path: name)
    _ = try await waitFor(receiver) {
        $0.complete && $0.state != "moving" && fm.fileExists(atPath: local.path)
    }
    #expect(try Data(contentsOf: local) == bytes)
    #expect(try await receiver.synchronize().completions.isEmpty)
    automation.paused = false
    try await receiver.setAutomation(automation)
    var completions = [CompletionEvent]()
    for _ in 0..<100 {
        let snapshot = try await receiver.synchronize()
        completions.append(contentsOf: snapshot.completions)
        if !completions.isEmpty || snapshot.events.contains(where: { $0.result == .failed }) { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    if conflict {
        #expect(completions.isEmpty)
        #expect(try Data(contentsOf: final) == existing)
        #expect(try Data(contentsOf: local) == bytes)
        #expect(try await receiver.synchronize().events.contains { $0.result == .failed })
    } else {
        #expect(completions.count == 1)
        #expect(completions.first?.row.savePath == archive.path)
        #expect(completions.first?.plan.reveal == true && completions.first?.plan.notify == true)
        #expect(try Data(contentsOf: final) == bytes)
        #expect(!fm.fileExists(atPath: local.path))
    }
    await receiver.stop()
    await sender.stop()
    try await receiver.start(profile: profile)
    #expect(try await receiver.synchronize().completions.isEmpty)
    #expect(await receiver.profile.transfers[key]?.completion == nil)
    await receiver.stop()
}

@Test(.timeLimit(.minutes(1))) func networkHoldAndLoopbackTransfer() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let seed = root.appending(path: "Seed")
    let destination = root.appending(path: "Received")
    let file = root.appending(path: "sample.torrent")
    let fm = FileManager.default
    try fm.createDirectory(at: seed, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let content = seed.appending(path: "Sample.bin")
    let bytes = Data(repeating: 27, count: 524288)
    try bytes.write(to: content)
    let metadata = try await Engine.create(
        source: content, format: "v1", trackers: [], comment: "", isPrivate: true
    ) { _ in }
    try metadata.write(to: file)
    let loopback = try #require(NetworkDevice.available().first { $0.name == "lo0" })
    let devices = Mutex([loopback])
    let sender = Engine(localOnly: true)
    let receiver = Engine(testDevices: { devices.withLock { $0 } })
    do {
        try await sender.start(profile: root.appending(path: "Seeder"))
        let library = root.appending(path: "Receiver")
        try await receiver.start(profile: library)
        var draft = Addition(preferences: await sender.preferences, url: file)
        draft.metadata = try await sender.parse(file)
        draft.destination = seed.path
        let id = try await sender.add(draft)
        _ = try await waitFor(sender) { $0.status == "Seeding" }
        var prefs = await receiver.preferences
        prefs.networkInterface = "lo0"
        try await receiver.update(prefs)
        draft.metadata = try await receiver.parse(file)
        draft.destination = destination.path
        try await receiver.add(draft)
        try await receiver.perform(.force(true), ids: [id])
        let peer = "127.0.0.1:\(await sender.port)"
        devices.withLock { $0 = [] }
        let held = try await receiver.synchronize()
        #expect(held.network == .unavailable("lo0"))
        #expect(held.rows?.first?.status == "Network paused")
        #expect(await receiver.port == 0)
        await #expect(throws: EngineFailure.self) { try await receiver.perform(.peer(peer), ids: [id]) }
        try await receiver.perform(.stop, ids: [id])
        devices.withLock { $0 = [loopback] }
        #expect(try await receiver.synchronize().network == .confirm("lo0"))
        try await receiver.confirmInterface("lo0")
        _ = try await waitFor(receiver) { $0.stopped }
        try await receiver.perform(.start, ids: [id])
        try await receiver.perform(.peer(peer), ids: [id])
        _ = try await waitFor(receiver) { $0.complete }
        #expect(try Data(contentsOf: destination.appending(path: "Sample.bin")) == bytes)
        devices.withLock { $0 = [] }
        #expect(try await receiver.synchronize().rows?.first?.status == "Network paused")
        #expect(await receiver.stop() == nil)
        try await receiver.start(profile: library)
        #expect(try await receiver.synchronize().network == .unavailable("lo0"))
        devices.withLock { $0 = [loopback] }
        #expect(try await receiver.synchronize().network == .confirm("lo0"))
        try await receiver.confirmInterface("lo0")
        _ = try await waitFor(receiver) { $0.status == "Seeding" }
        #expect(await receiver.stop() == nil)
        #expect(await sender.stop() == nil)
    } catch {
        await receiver.stop()
        await sender.stop()
        throw error
    }
}
