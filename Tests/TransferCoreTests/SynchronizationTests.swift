// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Testing

@testable import TransferCore

@Test func independentProfilesCategoriesAndRefresh() async throws {
    let engine = Engine(localOnly: true)
    let other = Engine(localOnly: true)
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try await engine.start(profile: root)
    await #expect(throws: EngineFailure.self) { try await other.start(profile: root) }
    let snapshot = try await engine.synchronize()
    #expect(snapshot.categories.isEmpty && snapshot.fullUpdate)
    #expect(try await engine.synchronize().rows == nil)
    var draft = Addition(preferences: await engine.preferences)
    draft.source = "magnet:?xt=urn:btih:" + String(repeating: "2", count: 40)
    draft.destination = root.path
    draft.sequential = true
    draft.name = "Sample"
    draft.tags = "Keep"
    draft.start = false
    let first = try await engine.category("  Books  ", folder: "")
    draft.useNewCategory(first, folder: "")
    #expect(draft.category == "Books" && draft.destination == root.path)
    await #expect(throws: EngineFailure.self) { try await engine.category("books", folder: "") }
    await #expect(throws: EngineFailure.self) { try await engine.category(" ", folder: "") }
    await #expect(throws: EngineFailure.self) {
        try await engine.category("Invalid", folder: "/Volumes/\(UUID())/missing")
    }
    let path = root.appending(path: "Documents").path
    let second = try await engine.category("Papers", folder: path)
    draft.useNewCategory(second, folder: path)
    #expect(draft.destination == path && draft.category == "Papers")
    #expect(draft.name == "Sample" && draft.tags == "Keep" && draft.sequential && !draft.start)
    #expect(try await engine.synchronize(reset: true).rows?.isEmpty == true)
    try await engine.toggleLimits()
    await engine.stop()
    await #expect(throws: EngineFailure.self) { try await engine.category("Offline", folder: "") }
    try await other.start(profile: root)
    let restored = try await other.synchronize()
    #expect(restored.categoryPaths == ["Books": "", "Papers": path])
    #expect(restored.alternate)
    await other.stop()
}

@Test func feedEnclosures() throws {
    let source =
        "<rss><channel><item><guid>1</guid><title>Sample</title><enclosure url=\"https://example.org/test.torrent\"/></item></channel></rss>"
    let feed = try FeedReader().parse(Data(source.utf8), url: "https://example.org", read: ["1"])
    #expect(feed.articles.first?.torrentURL == "https://example.org/test.torrent")
    #expect(feed.articles.first?.isRead == true)
}
