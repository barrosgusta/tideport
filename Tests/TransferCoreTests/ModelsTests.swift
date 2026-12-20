// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Testing

@testable import TransferCore

@Test func validatesInput() {
    #expect(Addition.accepts("https://example.org/sample.torrent"))
    #expect(Addition.accepts("magnet:?xt=urn:btih:1234567890123456789012345678901234567890"))
    #expect(!Addition.accepts("file:///etc/hosts"))
    #expect(!Addition.accepts("https://example.org/one\nhttps://example.org/two"))
    #expect(!Addition.accepts("magnet:?dn=Name"))
    #expect(!Addition.accepts("magnet:?xt=urn:btih:123"))
    #expect(Addition.accepts("magnet:?xt=urn:btih:" + String(repeating: "Q", count: 32)))
    #expect(Addition.accepts("magnet:?xt=urn:btmh:1220" + String(repeating: "e", count: 64)))
}

@Test func selectionMustFitEachStorageFolder() {
    var prefs = Preferences.defaults
    prefs.savePath = "/final"
    prefs.tempPathEnabled = true
    prefs.tempPath = "/incoming"
    var draft = Addition(preferences: prefs)
    draft.completion.folder = "/archive"
    let exactly = Destination(available: 1_000, problem: nil)
    let short = Destination(available: 999, problem: nil)
    let full = Dictionary(uniqueKeysWithValues: draft.storagePaths.map { ($0, exactly) })
    #expect(Set(draft.storagePaths) == ["/final", "/incoming", "/archive"])
    #expect(draft.selectedSize == nil)
    #expect(draft.storageProblem(in: full) == nil)
    draft.metadata = Metadata(
        token: UUID(), hash: "sample",
        info: .init(
            name: "Sample", length: 1_000,
            files: [
                .init(path: "one", length: 700, priority: 4),
                .init(path: "two", length: 300, priority: 4),
            ]))
    #expect(draft.storageProblem(in: full) == nil)
    for path in draft.storagePaths {
        var readings = full
        readings[path] = short
        #expect(draft.storageProblem(in: readings)?.contains(path) == true)
        draft.skipped = [1]
        #expect(draft.selectedSize == 700)
        #expect(draft.storageProblem(in: readings) == nil)
        draft.skipped = []
        readings[path] = Destination(available: nil, problem: nil)
        #expect(draft.storageProblem(in: readings) != nil)
        readings[path] = Destination(available: nil, problem: "Unavailable")
        #expect(draft.storageProblem(in: readings)?.contains("Unavailable") == true)
        #expect(draft.storageProblem(in: full) == nil)
    }
}

@Test func preflightRejectsOversizedTorrentWithoutWritingFiles() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let capacity = try #require(await Destination.inspect(root.path).available)
    var draft = Addition(preferences: .defaults)
    draft.destination = root.path
    draft.metadata = Metadata(
        token: UUID(), hash: "sample",
        info: .init(
            name: "Large", length: capacity + 1_000_000_000_000,
            files: [
                .init(path: "large", length: capacity + 1_000_000_000_000, priority: 4)
            ]))
    await #expect(throws: EngineFailure.self) { try await draft.checkStorage() }
    #expect(!FileManager.default.fileExists(atPath: root.path))
}
