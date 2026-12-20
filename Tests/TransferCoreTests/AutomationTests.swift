// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Testing

@testable import TransferCore

private func condition(_ field: Condition.Field, _ value: String, exclude: Bool = false) -> Condition {
    var result = Condition()
    result.field = field
    result.value = value
    result.exclude = exclude
    return result
}

private func rssRule() -> DownloadRule {
    var rule = DownloadRule()
    rule.name = "Workstation"
    rule.enabled = true
    rule.source = .rss
    rule.autoDownload = true
    rule.conditions = [condition(.name, "Fedora"), condition(.name, "beta", exclude: true)]
    rule.category = "Linux"
    rule.tags = "arm64"
    rule.priority = .high
    return rule
}

@Test func ruleScopePrecedenceAndUnknownMetadata() throws {
    var draft = Addition(preferences: .defaults)
    draft.source = "magnet:?xt=urn:btih:" + String(repeating: "a", count: 40) + "&dn=Fedora"
    var rule = rssRule()
    #expect(!rule.matches(RuleInput(draft)))
    rule.source = .magnet
    #expect(!rule.valid)
    rule.autoDownload = false
    #expect(rule.matches(RuleInput(draft)))
    rule.conditions.append(condition(.larger, "5", exclude: true))
    #expect(!rule.matches(RuleInput(draft)))
    rule.matchAll = false
    #expect(!rule.matches(RuleInput(draft)))
    rule.conditions[2].exclude = false
    #expect(rule.matches(RuleInput(draft)))
    rule.conditions[2].exclude = true
    rule.matchAll = true
    rule.conditions.append(condition(.type, ".ISO"))
    draft.metadata = Metadata(
        token: UUID(), hash: "fixture",
        info: .init(
            name: "Fedora", length: 1024, files: [.init(path: "Archive/test.iso", length: 1024, priority: 1)])
    )
    draft.tags = "Keep, ARM64"
    var other = DownloadRule()
    other.name = "Custom location"
    other.enabled = true
    other.conditions = [condition(.smaller, "1")]
    other.destination = "/Other"
    other.tags = "Linux, keep"
    other.priority = .low
    other.completion.reveal = true
    var automation = Automation()
    automation.rules = [rule, other]
    let result = automation.applying(to: draft, paths: ["Linux": "/Linux"], defaultFolder: "/Downloads")
    #expect(result.appliedRules == ["Workstation", "Custom location"])
    #expect(result.category == "Linux" && result.destination == "/Other" && result.priority == .low)
    #expect(result.tags == "Keep, ARM64, Linux" && result.completion.reveal)
    automation.paused = true
    #expect(automation.matching(RuleInput(draft)).isEmpty)
    #expect(try JSONDecoder().decode(Automation.self, from: JSONEncoder().encode(automation)) == automation)
}

private func feed(_ url: String, _ entries: [(String, String, String)]) throws -> Feed {
    let items = entries.map { id, title, hash in
        "<item><guid>\(id)</guid><title>\(title)</title><link>magnet:?xt=urn:btih:\(String(repeating: hash,count:40))&amp;dn=\(title)</link></item>"
    }.joined()
    return try FeedReader().parse(Data("<rss><channel>\(items)</channel></rss>".utf8), url: url, read: [])
}

@Test func rssBaselinePauseDeduplicationAndRestart() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    var prefs = await engine.preferences
    prefs.rssProcessingEnabled = true
    prefs.addStoppedEnabled = true
    prefs.savePath = root.path
    prefs.rssMinutes = 30
    try await engine.update(prefs)
    let linux = root.appending(path: "Linux").path
    try await engine.category("Linux", folder: linux)
    var settings = Automation()
    settings.rules = [rssRule()]
    try await engine.setAutomation(settings)
    let a = "https://a.example/feed"
    let b = "https://b.example/feed"
    for url in [a, b] {
        try await engine.feed(.subscribe, url: url)
        try await engine.processFeed(feed(url, [("old", "Fedora", "a")]), ticket: engine.feedGeneration)
    }
    #expect(try await engine.synchronize().rows?.isEmpty == true)
    let next = try feed(a, [("old", "Fedora", "a"), ("ignored", "Fedora beta", "b"), ("new", "Fedora", "c")])
    try await engine.processFeed(next, ticket: engine.feedGeneration)
    let snapshot = try await engine.synchronize(reset: true)
    let row = try #require(snapshot.rows?.first)
    #expect(snapshot.rows?.count == 1 && row.stopped)
    #expect(row.category == "Linux" && row.tags == "arm64" && row.savePath == linux)
    #expect(row.origin == .rss && row.originLocation == a && row.hash == String(repeating: "c", count: 40))
    #expect(snapshot.events.contains { $0.result == .skipped && $0.title == "Fedora beta" })
    try await engine.perform(.remove(deleteFiles: false), ids: [row.id])
    await engine.stop()
    try await engine.start(profile: root)
    #expect(await engine.preferences.rssMinutes == 30)
    #expect(await engine.automation == settings)
    try await engine.processFeed(next, ticket: engine.feedGeneration)
    try await engine.processFeed(feed(b, [("changed", "Fedora remix", "c")]), ticket: engine.feedGeneration)
    #expect(try await engine.synchronize(reset: true).rows?.isEmpty == true)
    let stale = await engine.feedGeneration
    settings.paused = true
    try await engine.setAutomation(settings)
    let paused = try feed(a, [("paused", "Fedora", "d")])
    try await engine.processFeed(paused, ticket: stale)
    try await engine.processFeed(paused, ticket: engine.feedGeneration)
    settings.paused = false
    try await engine.setAutomation(settings)
    try await engine.processFeed(paused, ticket: engine.feedGeneration)
    #expect(try await engine.synchronize(reset: true).rows?.isEmpty == true)
    try await engine.processFeed(feed(a, [("latest", "Fedora", "e")]), ticket: engine.feedGeneration)
    #expect(try await engine.synchronize(reset: true).rows?.count == 1)
    await engine.stop()
}

@Test func downloadWindowRespectsManualStopsAndPower() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    var prefs = await engine.preferences
    prefs.options.onBattery = true
    try await engine.update(prefs)
    var draft = Addition(preferences: prefs)
    draft.source = "magnet:?xt=urn:btih:" + String(repeating: "3", count: 40)
    draft.destination = root.path
    draft.schedule.enabled = true
    let today = Calendar.current.component(.weekday, from: .now)
    draft.schedule.weekdays = [today % 7 + 1]
    let id = try await engine.add(draft)
    let snapshot = try await engine.synchronize()
    #expect(snapshot.holds[id] == "Outside schedule" && snapshot.rows?.first?.stopped == true)
    await engine.stop()
    try await engine.start(profile: root)
    #expect(try await engine.synchronize().holds[id] == "Outside schedule")
    await engine.powerChanged(onBattery: true)
    try await engine.perform(.schedule(SpeedSchedule()), ids: [id])
    #expect(try await engine.synchronize().holds[id] == "On battery")
    await engine.powerChanged(onBattery: false)
    #expect(try await engine.synchronize().holds.isEmpty)
    #expect(try await engine.synchronize(reset: true).rows?.first?.stopped == false)
    try await engine.perform(.schedule(draft.schedule), ids: [id])
    #expect(try await engine.synchronize().holds[id] == "Outside schedule")
    try await engine.perform(.stop, ids: [id])
    try await engine.perform(.schedule(SpeedSchedule()), ids: [id])
    let stopped = try await engine.synchronize(reset: true)
    #expect(stopped.holds.isEmpty && stopped.rows?.first?.stopped == true)
    await engine.stop()
}

@Test func upgradeKeepsPriorPreferencesAndSubscriptions() throws {
    var older = Profile()
    older.preferences.options.reserveMiB = 777
    older.subscriptions = ["https://example.com/rss": ["1"]]
    let data = try JSONEncoder().encode(older)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json["automation"] == nil && json["rss"] == nil)
    let loaded = try JSONDecoder().decode(Profile.self, from: data)
    #expect(loaded.preferences.options.reserveMiB == 777 && loaded.subscriptions == older.subscriptions)
    #expect(loaded.preferences.rssMinutes == 15)
    #expect(loaded.automation == nil && loaded.events == nil)
}

@Test func pollFeedAndImportTorrentEnclosure() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let data = Data(
        "d4:infod6:lengthi5e4:name9:Demo1.txt12:piece lengthi16384e6:pieces20:012345678901234567897:privatei1eee"
            .utf8)
    let metadata = try LoopbackTracker(body: data)
    defer { metadata.stop() }
    let link = try #require(try await metadata.announce().removingPercentEncoding)
    let xml = """
        <rss><channel>
        <item><guid>old</guid><title>Fedora</title><pubDate>Sat, 01 Jan 2000 00:00:00 GMT</pubDate><link>magnet:?xt=urn:btih:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa</link></item>
        <item><guid>fresh</guid><title>Fedora</title><enclosure url="\(link)"/></item>
        </channel></rss>
        """
    let server = try LoopbackTracker(body: Data(xml.utf8))
    defer { server.stop() }
    let url = try #require(try await server.announce().removingPercentEncoding)
    try await engine.feed(.subscribe, url: url)
    var prefs = await engine.preferences
    prefs.savePath = root.path
    prefs.addStoppedEnabled = true
    prefs.rssProcessingEnabled = true
    prefs.options.onBattery = true
    try await engine.update(prefs)
    var automation = Automation()
    var rule = rssRule()
    rule.conditions.append(condition(.type, "txt"))
    automation.rules = [rule]
    try await engine.setAutomation(automation)
    try await engine.processFeed(feed(url, []), ticket: engine.feedGeneration)
    await engine.powerChanged(onBattery: true)
    _ = await engine.subscriptions()
    #expect(await engine.lastFetched.isEmpty)
    await engine.powerChanged(onBattery: false)
    let feeds = await engine.subscriptions()
    #expect(feeds[url]?.articles.count == 2)
    #expect(feeds[url]?.articles.last?.isRead == true)
    let snapshot = try await engine.synchronize(reset: true)
    #expect(snapshot.rows?.count == 1)
    #expect(snapshot.rows?.first?.tags == "arm64" && snapshot.rows?.first?.stopped == true)
    #expect(!snapshot.events.contains { $0.result == .failed })
    let checked = await engine.lastFetched[url]
    _ = await engine.subscriptions()
    #expect(checked != nil)
    #expect(await engine.lastFetched[url] == checked)
    await engine.stop()
}

@Test func watchedImportRejectsExistingData() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let engine = Engine(localOnly: true)
    try await engine.start(profile: root)
    let original = root.appending(path: "Demo1.txt")
    let file = root.appending(path: "input.torrent")
    let data = Data(
        "d4:infod6:lengthi5e4:name9:Demo1.txt12:piece lengthi16384e6:pieces20:012345678901234567897:privatei1eee"
            .utf8)
    try data.write(to: file)
    try Data("preserve".utf8).write(to: original)
    var draft = Addition(preferences: await engine.preferences, url: file)
    draft.destination = root.path
    draft.origin = .watched
    draft.metadata = try await engine.parse(file)
    await #expect(throws: EngineFailure.self) { try await engine.add(draft) }
    #expect(try Data(contentsOf: original) == Data("preserve".utf8))
    #expect(try await engine.synchronize().rows?.isEmpty == true)
    await engine.stop()
}
