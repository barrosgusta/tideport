// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Testing
import TransferCore

@testable import Tideport

@Test func activityLinksAcceptOnlyCanonicalControlTokens() throws {
    let token = UUID().uuidString
    let url = try #require(DownloadLink.url(token))
    #expect(DownloadLink.token(url) == token)
    #expect(DownloadLink.url("example.torrent") == nil)
    for invalid in [
        "https://download/\(token)", "tideport-activity://start/\(token)",
        "tideport-activity://download/another/\(token)", "tideport-activity://download/\(token)?resume=1",
        "tideport-activity://download/all", "tideport-activity://download/\(token)#extra",
    ] {
        let link = try #require(URL(string: invalid))
        #expect(DownloadLink.token(link) == nil)
    }
}

@Test @MainActor func activityControlsExpireAndPreservePrivacy() async throws {
    let library = try sampleLibrary()
    let controls = DownloadControls()
    controls.setAuthorization(true)
    let sample = try #require(DownloadSnapshot(library: library, hideNames: true))
    let state = controls.bind(sample)
    let row = try #require(state.rows.first)
    let token = try #require(row.token)
    #expect(row.action == "Pause")
    #expect(row.accessibilitySummary.contains("Download 1, 73 percent"))
    #expect(controls.bind(sample).rows.first?.token == token)
    let payload = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
    #expect(payload.utf8.count < 4096)
    for item in library.torrents {
        #expect(!payload.contains(item.name))
        #expect(!payload.contains(item.id))
        #expect(!payload.contains(item.savePath))
    }
    controls.setAuthorization(false)
    #expect(!controls.authorized)
    await #expect(throws: CancellationError.self) { try await controls.perform(token, library: library) }
    controls.setAuthorization(true)
    #expect(controls.bind(sample).rows.first?.token != token)
    await #expect(throws: CancellationError.self) { try await controls.perform(token, library: library) }
}

@Test @MainActor func activityRejectsHeldOrMissingDownloads() async throws {
    let library = try sampleLibrary()
    let controls = DownloadControls()
    controls.setAuthorization(true)
    let sample = try #require(DownloadSnapshot(library: library, hideNames: false))
    let token = try #require(controls.bind(sample).rows.first?.token)
    library.network = .confirm("utun4")
    await #expect(throws: CancellationError.self) { try await controls.perform(token, library: library) }
    library.network = .automatic
    library.holds[sample.ids[0]] = "Schedule"
    await #expect(throws: CancellationError.self) { try await controls.perform(token, library: library) }
    library.holds.removeAll()
    library.torrents.removeFirst()
    await #expect(throws: CancellationError.self) { try await controls.perform(token, library: library) }
}

@Test @MainActor func activityOnlyReportsConfirmedCompletions() throws {
    let library = try sampleLibrary()
    let finished = library.torrents.filter(\.complete).map(\.id)
    #expect(DownloadActivityState.didComplete(finished, in: library))
    #expect(!DownloadActivityState.didComplete([], in: library))
    #expect(!DownloadActivityState.didComplete(finished + ["removed"], in: library))
    #expect(!DownloadActivityState.didComplete(library.torrents.map(\.id), in: library))
    let final = DownloadActivityState.final(completed: true)
    #expect(final.rows.isEmpty && final.privateMode && final.percent == 100)
    #expect(final.summary == "Downloads complete")
    let stopped = DownloadActivityState.final(completed: false)
    #expect(stopped.rows.isEmpty && stopped.privateMode && stopped.percent != 100)
    #expect(stopped.summary == "Download activity ended")
}

@Test @MainActor func activityPausesAndResumesOnlyItsOwnTransfer() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(profile: root, localOnly: true)
    await library.connect()
    let controls = DownloadControls()
    controls.setAuthorization(true)
    let sample = try sampleLibrary().torrents
    let receiving = sample[0]
    let stopped = sample[2]
    for row in [receiving, stopped] {
        var input = Addition(preferences: await library.engine.preferences)
        input.source = "magnet:?xt=urn:btih:" + row.id
        input.destination = root.path
        input.start = !row.stopped
        let id = try await library.engine.add(input)
        #expect(id == row.id)
    }
    // Inject the initial speed without contacting peers. All commands and
    // subsequent snapshots go through the isolated libtorrent session.
    library.torrents = [receiving, stopped]
    let initial = try #require(DownloadSnapshot(library: library, hideNames: false))
    let pause = try #require(controls.bind(initial).rows.first?.token)
    try await controls.perform(pause, library: library)
    #expect(library.torrents.filter(\.stopped).count == 2)
    await #expect(throws: CancellationError.self) { try await controls.perform(pause, library: library) }
    let paused = try #require(DownloadSnapshot(library: library, hideNames: true, paused: controls.paused))
    #expect(paused.ids == [receiving.id])
    let row = try #require(controls.bind(paused).rows.first)
    #expect(row.action == "Resume" && row.detail == "Paused")
    let resume = try #require(row.token)
    #expect(resume != pause)
    try await controls.perform(resume, library: library)
    #expect(library.torrents.filter(\.stopped).map(\.id) == [stopped.id])
    #expect(controls.paused.isEmpty)
    #expect(await library.shutdown() == nil)
}
