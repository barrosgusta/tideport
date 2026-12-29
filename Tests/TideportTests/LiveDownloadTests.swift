// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Testing
import TransferCore

@testable import Tideport

@Test func buildIdentitiesKeepProfilesAndActivityLinksSeparate() throws {
    let host = "io.github.barrosgusta.Tideport"
    let release = LibraryPaths(bundleID: host)
    let dev = LibraryPaths(bundleID: host + ".Dev")
    #expect(release.profile == URL.applicationSupportDirectory.appending(path: "Tideport"))
    #expect(release.downloads == URL.downloadsDirectory.appending(path: "Tideport"))
    #expect(dev.profile == URL.applicationSupportDirectory.appending(path: "Tideport Dev"))
    #expect(dev.downloads == URL.downloadsDirectory.appending(path: "Tideport Dev"))
    #expect(LibraryPaths(bundleID: nil).profile == dev.profile)
    for suffix in ["", ".Activity"] {
        #expect(DownloadLink.scheme(for: host + suffix) == "tideport-activity")
        #expect(DownloadLink.scheme(for: host + ".Dev" + suffix) == "tideport-dev-activity")
    }
    let token = UUID().uuidString
    let other = DownloadLink.scheme == "tideport-activity" ? "tideport-dev-activity" : "tideport-activity"
    for target in [DownloadLink.Destination.show, .download] {
        let url = try #require(URL(string: "\(other)://\(target.rawValue)/\(token)"))
        #expect(DownloadLink.token(url, destination: target) == nil)
    }
}

@Test func activityLinksAcceptOnlyCanonicalControlTokens() throws {
    let token = UUID().uuidString
    let url = try #require(DownloadLink.url(token))
    #expect(DownloadLink.token(url) == token)
    #expect(DownloadLink.url("example.torrent") == nil)
    for invalid in [
        "https://download/\(token)", "\(DownloadLink.scheme)://start/\(token)",
        "\(DownloadLink.scheme)://download/another/\(token)",
        "\(DownloadLink.scheme)://download/\(token)?resume=1",
        "\(DownloadLink.scheme)://download/all", "\(DownloadLink.scheme)://download/\(token)#extra",
    ] {
        let link = try #require(URL(string: invalid))
        #expect(DownloadLink.token(link) == nil)
    }
}

@Test @MainActor func activityHeaderCountsVisibleRowsWithoutChangingOverallSummary() throws {
    for (extra, header) in [(0, "1 download"), (1, "2 downloads"), (4, "2 of 5 downloads")] {
        let library = try sampleLibrary(extraDownloads: extra)
        for hideNames in [true, false] {
            let snapshot = try #require(DownloadSnapshot(library: library, hideNames: hideNames))
            let state = snapshot.state
            #expect(state.cardTitle == header)
            #expect(state.summary == "\(state.title), \(state.percent) percent")
        }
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

@Test @MainActor func failedActivityPauseDoesNotClaimAManualStop() async throws {
    // Sample data has no running engine, so the pause request must fail.
    let library = try sampleLibrary()
    let controls = DownloadControls()
    controls.setAuthorization(true)
    let sample = try #require(DownloadSnapshot(library: library, hideNames: false))
    let token = try #require(controls.bind(sample).rows.first?.token)
    await #expect(throws: EngineFailure.self) { try await controls.perform(token, library: library) }
    #expect(controls.paused.isEmpty)
    #expect(controls.bind(sample).rows.first?.token == token)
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
    // A queued refresh can still report the old speed after the pause command returns.
    _ = controls.bind(initial)
    #expect(controls.paused == [receiving.id])
    let paused = try #require(DownloadSnapshot(library: library, hideNames: true, paused: controls.paused))
    #expect(paused.ids == [receiving.id])
    let row = try #require(controls.bind(paused).rows.first)
    #expect(row.action == "Resume" && row.detail == "Paused")
    let resume = try #require(row.token)
    #expect(resume != pause)
    try await controls.perform(resume, library: library)
    #expect(library.torrents.filter(\.stopped).map(\.id) == [stopped.id])
    #expect(controls.paused.isEmpty)
    let resuming = try #require(
        DownloadSnapshot(library: library, hideNames: true, retaining: controls.retained))
    #expect(resuming.ids == [receiving.id])
    #expect(resuming.waiting == [receiving.id])
    #expect(await library.shutdown() == nil)
}

@Test @MainActor func downloadTitleLinksOnlyRevealCurrentRows() throws {
    let library = try sampleLibrary(extraDownloads: 4)
    let controls = DownloadControls()
    controls.setAuthorization(true)
    let snapshot = try #require(DownloadSnapshot(library: library, hideNames: true))
    let state = controls.bind(snapshot)
    #expect(state.count == 5 && state.rows.count == 2 && state.additionalCount == 3)
    let token = try #require(state.rows.last?.token)
    let url = try #require(DownloadLink.url(token, destination: .show))
    #expect(DownloadLink.token(url, destination: .show) == token)
    #expect(DownloadLink.token(url) == nil)
    #expect(!url.absoluteString.contains(snapshot.ids[1]))
    #expect(controls.transferID(for: token, library: library) == snapshot.ids[1])
    let button = try #require(DownloadLink.url(token))
    #expect(DownloadLink.token(button, destination: .show) == nil)
    library.torrents.removeAll { $0.id == snapshot.ids[1] }
    #expect(controls.transferID(for: token, library: library) == nil)
    controls.clear()
    let first = try #require(state.rows.first?.token)
    #expect(controls.transferID(for: first, library: library) == nil)
}

@Test @MainActor func onlyPreviouslyActiveDownloadsGetGrace() async throws {
    let library = try sampleLibrary()
    let slow = try sampleLibrary(speed: 0)
    let controls = DownloadControls(grace: .milliseconds(80))
    controls.setAuthorization(true)
    #expect(DownloadSnapshot(library: slow, hideNames: false) == nil)
    let running = try #require(DownloadSnapshot(library: library, hideNames: false))
    let token = controls.bind(running).rows.first?.token
    let waiting = try #require(
        DownloadSnapshot(library: slow, hideNames: false, retaining: controls.retained))
    #expect(waiting.ids == running.ids)
    #expect(controls.bind(waiting).rows.first?.detail == "Waiting for data")
    #expect(controls.bind(running).rows.first?.token == token)
    try await Task.sleep(for: .milliseconds(160))
    #expect(controls.retained == Set(running.ids))
    _ = controls.bind(waiting)
    for _ in 0..<30 where !controls.retained.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    #expect(controls.retained.isEmpty)
    #expect(DownloadSnapshot(library: slow, hideNames: false, retaining: controls.retained) == nil)
}

@Test @MainActor func graceNeverResumesOtherTransfersOrOverridesHolds() throws {
    let library = try sampleLibrary(speed: 0)
    let ids = Set(library.torrents.map(\.id))
    let row = try #require(library.torrents.first)
    let snapshot = try #require(DownloadSnapshot(library: library, hideNames: false, retaining: ids))
    #expect(snapshot.ids == [row.id])
    library.holds[row.id] = "Schedule"
    #expect(DownloadSnapshot(library: library, hideNames: false, retaining: ids) == nil)
    library.holds.removeAll()
    library.network = .unavailable("utun4")
    #expect(DownloadSnapshot(library: library, hideNames: false, retaining: ids) == nil)
}
