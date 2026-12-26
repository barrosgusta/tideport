// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import Network
import SwiftUI
import TransferCore
import UniformTypeIdentifiers

struct SpeedSample: Identifiable {
    let date: Date
    let download, upload: Int64
    var id: Date { date }
}

enum Editor: Identifiable {
    case rename(Torrent)
    case tags([Torrent])
    case category
    case categoryFolder(String)
    case limits([Torrent])
    case tracker(Torrent)
    case peer(Torrent)
    case feed
    case rule(DownloadRule)
    case schedule(Torrent)
    var id: String { title }
    var title: String {
        switch self {
        case .rename: "Rename Torrent"
        case .tags: "Set Tags"
        case .category: "New Category"
        case .categoryFolder: "Category Folder"
        case .limits: "Seeding Limits"
        case .tracker: "Add Tracker"
        case .peer: "Add Peer"
        case .feed: "Add RSS Feed"
        case .rule(let model): model.smart ? "Smart Folder" : "Download Rule"
        case .schedule: "Download Schedule"
        }
    }
    var value: String {
        switch self {
        case .rename(let item): item.name
        case .tags(let rows): rows.count == 1 ? rows[0].tags : ""
        default: ""
        }
    }
}

@MainActor @Observable
final class Library {
    let engine: Engine
    let storage: Storage
    let desktop: DesktopIntegration
    let remote = RemoteViewer()
    var automation = Automation() {
        didSet {
            if case .smart(let id, _) = section {
                section =
                    automation.folders.first(where: { $0.id == id }).map { .smart(id, $0.name) }
                    ?? .transfers(.all)
            }
        }
    }
    var events = [AutomationEvent]()
    var feedURLs = [String]()
    @ObservationIgnored private var feedMonitor: Task<Void, Never>?
    @ObservationIgnored private var nextFolderUpdate = Date.distantPast
    var recovery = [RecoveryIssue]()
    var holds = [String: String]()
    var lowSpace = Set<String>()
    var previewURL: URL?
    var recoveryFolder: URL { profile.appending(path: "Resume") }
    var batch: ImportBatch?
    var scanning = false
    @ObservationIgnored private var watcher: Task<Void, Never>?
    var categoryPaths = [String: String]()
    private let profile: URL
    init(profile: URL = URL.applicationSupportDirectory.appending(path: "Tideport"), localOnly: Bool = false)
    {
        self.profile = profile
        desktop = DesktopIntegration(enabled: !localOnly)
        storage = Storage(profile: profile)
        engine = Engine(localOnly: localOnly)
    }

    var ready = false
    var starting = false
    var failure: String?
    var errorMessage: String?
    var preferences: Preferences?
    var version = ""
    var torrents: [Torrent] = [] {
        didSet {
            tags = Set(torrents.flatMap(\.tagNames)).sorted()
            rebuildVisible()
        }
    }
    private(set) var tags: [String] = []
    private(set) var visible: [Torrent] = []
    private(set) var history: [SpeedSample] = []
    private(set) var reconnectAttempts = 0
    private(set) var shuttingDown = false
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var needsRefresh = false
    @ObservationIgnored private var needsReset = false
    @ObservationIgnored private var nextRetry = Date.distantPast
    var pendingSelection: String?
    var notice: String?
    var showSpeeds = false
    var stats: TransferStats?
    var network = NetworkStatus.automatic
    @ObservationIgnored private var pathMonitor: NWPathMonitor?

    // Path events also arrive when the main window is closed. Regular snapshots
    // recheck non-default interfaces that may not change the system route.
    private func watchNetwork(_ enabled: Bool) {
        if !enabled {
            pathMonitor?.cancel()
            pathMonitor = nil
        } else if pathMonitor == nil && !shuttingDown {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
            pathMonitor = monitor
            monitor.start(queue: DispatchQueue(label: "Tideport.network"))
        }
    }
    var alternate = false
    var categories: [String] = []
    var section: SectionChoice? = .transfers(.all) { didSet { rebuildVisible() } }
    var query = "" { didSet { rebuildVisible() } }
    var selection: Set<String> = []
    var addition: Addition?
    var creator = false
    var editor: Editor?
    var removal: [Torrent] = []
    var pending: [(url: URL, category: String, start: Bool?, feed: String?, title: String?)] = []
    var sortOrder = [KeyPathComparator(\Torrent.addedOn, order: .reverse)] { didSet { rebuildVisible() } }
    private var refreshing = false

    private func rebuildVisible() {
        let scope = section ?? .transfers(.all)
        var filter: DownloadRule?
        if case .smart(let id, _) = scope { filter = automation.folders.first { $0.id == id } }
        visible = torrents.filter { item in
            (filter?.matches(RuleInput(item)) ?? scope.includes(item))
                && (query.isEmpty
                    || [item.name, item.category, item.tags, item.hash].contains {
                        $0.localizedCaseInsensitiveContains(query)
                    })
        }.sorted(using: sortOrder)
    }
    var selected: [Torrent] { selection.isEmpty ? [] : visible.filter { selection.contains($0.id) } }

    func startMonitoring() {
        guard monitor == nil, !shuttingDown else { return }
        feedMonitor = Task { [weak self] in
            while !Task.isCancelled {
                if let self, self.ready, self.preferences?.rssProcessingEnabled == true,
                    !self.automation.paused
                {
                    _ = await self.engine.subscriptions()
                }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                await self?.scanFolders()
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.shuttingDown else { return }
                if self.ready {
                    await self.refresh()
                } else if self.reconnectAttempts <= 3 && Date.now >= self.nextRetry {
                    await self.connect()
                }
                let seconds = self.ready && !NSApp.isActive && self.network == .automatic ? 5 : 1
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
        }
    }

    @discardableResult func shutdown() async -> String? {
        shuttingDown = true
        watchNetwork(false)
        feedMonitor?.cancel()
        feedMonitor = nil
        watcher?.cancel()
        watcher = nil
        monitor?.cancel()
        monitor = nil
        ready = false
        remote.stop()
        desktop.stop()
        return await engine.stop()
    }

    private func disconnected(_ error: Error) async {
        guard !shuttingDown else { return }
        ready = false
        watchNetwork(false)
        remote.stop()
        desktop.stop()
        failure = error.localizedDescription
        reconnectAttempts += 1
        nextRetry = Date.now.addingTimeInterval([1, 2, 4][min(reconnectAttempts - 1, 2)])
        await engine.stop()
    }

    func retry() async {
        reconnectAttempts = 0
        await connect()
    }

    func resume() async {
        guard !shuttingDown, monitor != nil else { return }
        if ready {
            await volumesChanged()
            await refresh(reset: true)
        } else {
            await retry()
        }
    }

    func volumeLeaving(_ path: String) async {
        let ids = storage.disconnect(path, rows: torrents)
        guard ready, !ids.isEmpty else { return }
        do {
            try await engine.perform(.stop, ids: ids)
            notice = "Waiting for the original drive to reconnect. \(storage.waiting) transfers on hold."
        } catch { errorMessage = error.localizedDescription }
    }

    func volumesChanged() async {
        let prior = storage.volumes
        let mounted = VolumeRecovery.mounted()
        for (path, id) in prior where mounted[path] != id { await volumeLeaving(path) }
        storage.refreshMounts(mounted)
        guard ready else { return }
        do {
            try await engine.restoreMounted()
            if !recovery.isEmpty { await refresh(reset: true) }
        } catch { errorMessage = error.localizedDescription }
        let ids = storage.resumable(torrents)
        guard ready, !ids.isEmpty else { return }
        do {
            try await engine.perform(.start, ids: ids)
            storage.forget(ids)
            notice = "Drive reconnected. Restarting \(ids.count) transfers."
        } catch { errorMessage = error.localizedDescription }
    }

    func connect() async {
        guard !starting && !ready && !shuttingDown && !refreshing else { return }
        starting = true
        failure = nil
        defer { starting = false }
        do {
            try await engine.start(
                profile: profile, onBattery: desktop.onBattery, knownDrives: storage.knownDrives)
            version = await engine.version
            preferences = await engine.preferences
            let snapshot = try await engine.synchronize()
            guard !shuttingDown else { return }
            if snapshot.restoredIndex {
                notice = "Recovered your library from its backup. The damaged index was preserved."
            }
            apply(snapshot)
            reconnectAttempts = 0
            ready = true
            await volumesChanged()
            presentNext()
        } catch {
            await disconnected(error)
        }
    }

    private func apply(_ snapshot: LibrarySnapshot) {
        if automation != snapshot.automation { automation = snapshot.automation }
        if events.first?.id != snapshot.events.first?.id { events = snapshot.events }
        if feedURLs != snapshot.feedURLs { feedURLs = snapshot.feedURLs }
        if case .smart = section, snapshot.rows == nil, nextFolderUpdate <= .now {
            nextFolderUpdate = Date.now.addingTimeInterval(30)
            rebuildVisible()
            selection.formIntersection(visible.map(\.id))
        }
        if let rows = snapshot.rows {
            torrents = rows
            selection.formIntersection(Set(visible.map(\.id)))
            if let pendingSelection, rows.contains(where: { $0.id == pendingSelection }) {
                selection = [pendingSelection]
                self.pendingSelection = nil
            }
        }
        if categoryPaths != snapshot.categoryPaths {
            categoryPaths = snapshot.categoryPaths
            categories = snapshot.categories
        }
        if network != snapshot.network { network = snapshot.network }
        watchNetwork(network != .automatic)
        if stats != snapshot.stats { stats = snapshot.stats }
        if alternate != snapshot.alternate { alternate = snapshot.alternate }
        let updateDesktop = snapshot.rows != nil || lowSpace != snapshot.lowSpace || holds != snapshot.holds
        if recovery != snapshot.recovery { recovery = snapshot.recovery }
        if holds != snapshot.holds { holds = snapshot.holds }
        if lowSpace != snapshot.lowSpace { lowSpace = snapshot.lowSpace }
        if updateDesktop, let preferences {
            desktop.apply(torrents: torrents, lowSpace: lowSpace, holds: holds, options: preferences.options)
        }
        for event in snapshot.completions {
            desktop.complete(event)
        }
        recordSpeed(snapshot.stats)
    }

    func recordSpeed(_ stats: TransferStats, at now: Date = .now) {
        if let last = history.last, now < last.date { history.removeAll() }
        if let last = history.last, now.timeIntervalSince(last.date) < 0.75 { history.removeLast() }
        history.removeAll { now.timeIntervalSince($0.date) > 300 }
        history.append(SpeedSample(date: now, download: stats.dlInfoSpeed, upload: stats.upInfoSpeed))
    }

    func refresh(reset: Bool = false) async {
        guard ready && !shuttingDown else { return }
        needsReset = needsReset || reset
        if refreshing {
            needsRefresh = true
            return
        }
        refreshing = true
        defer { refreshing = false }
        do {
            repeat {
                needsRefresh = false
                let reset = needsReset
                needsReset = false
                await engine.powerChanged(onBattery: desktop.onBattery)
                let snapshot = try await engine.synchronize(reset: reset)
                guard !shuttingDown else { return }
                apply(snapshot)
            } while needsRefresh
        } catch {
            await disconnected(error)
        }
    }

    func update(_ new: Preferences) async throws {
        try await engine.update(new)
        preferences = await engine.preferences
        await refresh(reset: true)
    }

    func perform(_ operation: @escaping @Sendable (Engine) async throws -> Void) {
        Task {
            do {
                try await operation(engine)
                await refresh()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func act(_ action: TransferAction, on rows: [Torrent]) {
        var ids = rows.map(\.id)
        switch action {
        case .stop, .remove, .move: storage.forget(ids)
        case .start, .force:
            ids.removeAll { storage.waitingForDrive($0) }
            if ids.count < rows.count {
                notice = "Transfers waiting for a drive will start when it reconnects."
            }
        default: break
        }
        guard !ids.isEmpty else { return }
        perform { [ids] engine in try await engine.perform(action, ids: ids) }
    }

    func receive(_ url: URL, feed: String? = nil, title: String? = nil) {
        guard
            (url.isFileURL && url.pathExtension.lowercased() == "torrent")
                || Addition.accepts(url.absoluteString)
        else {
            errorMessage = "Choose a .torrent file, magnet link or HTTP URL."
            return
        }
        pending.append((url, "", nil, feed, title))
        presentNext()
    }

    func presentNext() {
        guard ready, let preferences, addition == nil, batch == nil, !creator, editor == nil, removal.isEmpty,
            !pending.isEmpty
        else { return }
        let next = pending.removeFirst()
        var draft = Addition(preferences: preferences, url: next.url)
        draft.chooseCategory(next.category, paths: categoryPaths, defaultFolder: preferences.savePath)
        if let feed = next.feed {
            draft.origin = .rss
            draft.originLocation = feed
            draft.articleTitle = next.title
        }
        if let start = next.start { draft.start = start }
        addition = draft
    }

    func addLink() {
        guard let preferences, addition == nil else { return }
        addition = Addition(preferences: preferences)
    }

    func openFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { receive(panel.urls) }
    }

    func move(_ rows: [Torrent]) {
        if let path = chooseFolder() { act(.move(path), on: rows) }
    }
}

@MainActor
func chooseFolder() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    return panel.runModal() == .OK ? panel.url?.path : nil
}
