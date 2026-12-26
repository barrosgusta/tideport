// SPDX-License-Identifier: GPL-2.0-or-later
import Darwin
import Foundation
import TorrentBridge

package enum EngineFailure: LocalizedError {
    case stopped, invalidReply
    case rejected(String)
    package var errorDescription: String? {
        switch self {
        case .stopped: "The transfer engine is not running."
        case .invalidReply: "Invalid torrent metadata."
        case .rejected(let reason): reason
        }
    }
}

struct Record: Codable {
    var name, category, tags, destination, magnet: String
    var temporary: String?
    var origin: ImportSource?
    var originLocation: String?
    var fileTypes: Set<String>?
    var schedule: SpeedSchedule?
    var completion: CompletionPlan?
    var automaticHold: String?
    var manuallyStopped: Bool?
    var volumeIDs: [String: String]?
    var forced = false
    var firstLast = false
    var limits = [String: String]()
}

struct Profile: Codable {
    var preferences = Preferences.defaults
    var alternate = false
    var categories = [String: String]()
    var transfers = [String: Record]()
    var automation: Automation?
    var events: [AutomationEvent]?
    var rss: RSSHistory?
    var subscriptions = [String: Set<String>]()
}

package enum TransferAction: Sendable {
    case schedule(SpeedSchedule)
    case start, stop
    case force(Bool)
    case top, up, down, bottom, recheck, reannounce
    case sequential, firstLast
    case move(String)
    case rename(String)
    case tags(String)
    case category(String)
    case remove(deleteFiles: Bool)
    case priority(Int, Int)
    case tracker(String)
    case peer(String)
    case limits([String: String])
}

package actor Engine {
    nonisolated package var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let queue = DispatchSerialQueue(label: "Tideport.engine", qos: .userInitiated)
    private var native: TPSession?
    private var lock: FileHandle?
    var directory: URL?
    var recovery = [String: RecoveryIssue]()
    var restoredIndex = false
    var policy = PolicyState()
    private var previews = [UUID: TPSource]()
    private var fetching: UUID?
    private let localOnly: Bool
    let devices: @Sendable () -> [NetworkDevice]
    var binding = NetworkBinding()
    var requests = [UUID: URLSession]()
    var profile = Profile()
    var state = SyncState()
    var feedGeneration = UUID()
    var polling: UUID?
    var feeds = [String: Feed]()
    var lastFetched = [String: Date]()
    private var entries = [LogEntry]()
    var session: TPSession {
        get throws {
            guard let native else { throw EngineFailure.stopped }
            return native
        }
    }
    package init(localOnly: Bool = false) {
        self.localOnly = localOnly
        self.devices = NetworkDevice.available
    }

    // Synthetic interface events always use a loopback-only libtorrent session.
    init(testDevices: @escaping @Sendable () -> [NetworkDevice]) {
        localOnly = true
        devices = testDevices
    }
    package var preferences: Preferences { profile.preferences }
    package var version: String { native?.version ?? "" }
    var port: Int { native?.port ?? 0 }

    package func start(
        profile root: URL, onBattery: Bool = false, knownDrives: [String: [String: String]] = [:]
    ) throws {
        guard native == nil else { throw EngineFailure.rejected("This library is already open.") }
        let fm = FileManager.default
        let resume = root.appending(path: "Resume")
        try fm.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(root.appending(path: "session.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw EngineFailure.rejected("Can't open this library folder.") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw EngineFailure.rejected("Another Tideport session is using this library.")
        }
        try fm.createDirectory(at: resume, withIntermediateDirectories: true)
        let loaded = try LibraryFiles.load(root)
        profile = loaded.profile
        restoredIndex = loaded.fromBackup
        recovery = [:]
        policy = PolicyState(onBattery: onBattery)
        if let scheduled = preferences.options.schedule.active(at: .now) {
            profile.alternate = scheduled
            policy.schedule = scheduled
        }
        binding = NetworkBinding()
        if let name = preferences.networkInterface {
            binding.check(name, devices: devices(), startup: true)
        }
        let client = try TPSession(
            folder: resume, options: preferences.options(alternate: profile.alternate), localOnly: localOnly,
            interface: preferences.networkInterface, blocked: binding.status.blocked)
        directory = root
        lock = file
        native = client
        state = SyncState()
        for key in Array(profile.transfers.keys) {
            if let volumes = knownDrives[key] { profile.transfers[key]?.volumeIDs = volumes }
            restoreOne(key)
        }
        do { try persist() } catch {
            stop()
            throw error
        }
        log("Started libtorrent \(version). Restored \(profile.transfers.count - recovery.count) transfers.")
    }

    func persist(requireBackup: Bool = false) throws {
        guard let directory else { throw EngineFailure.stopped }
        let data = try JSONEncoder().encode(profile)
        try data.write(to: directory.appending(path: "Library.json"), options: .atomic)
        do { try data.write(to: directory.appending(path: "Library.backup.json"), options: .atomic) } catch {
            // Never accept a new binding if recovery could silently restore unrestricted networking.
            if requireBackup { throw error }
            log("Couldn’t back up the library. " + error.localizedDescription, warning: true)
        }
    }

    @discardableResult
    package func stop() -> String? {
        cancelRequests()
        native?.cancelPreview()
        var failure: String?
        do { try native?.checkpoint(true) } catch {
            failure = error.localizedDescription
            log(error.localizedDescription, warning: true)
        }
        native = nil
        previews.removeAll()
        fetching = nil
        feedGeneration = UUID()
        polling = nil
        feeds.removeAll()
        lastFetched.removeAll()
        directory = nil
        try? lock?.close()
        lock = nil
        return failure
    }

    func log(_ message: String, warning: Bool = false) {
        entries.append(
            LogEntry(
                id: (entries.last?.id ?? 0) + 1, type: warning ? 4 : 1,
                timestamp: Int64(Date().timeIntervalSince1970), message: message))
        if entries.count > 1000 { entries.removeFirst(entries.count - 1000) }
    }
    package func logs(after id: Int) -> [LogEntry] { entries.filter { $0.id > id } }

    package func update(_ new: Preferences, alternate: Bool? = nil) throws {
        try checkNetwork()
        let previous = profile
        let switching = new.networkInterface != preferences.networkInterface
        var access = binding
        var next = profile
        if switching {
            access.check(new.networkInterface, devices: devices(), confirm: true)
            if access.status.blocked {
                throw EngineFailure.rejected("This interface is unavailable. Refresh the list and try again.")
            }
            next.rss?.baselines.removeAll()
        }
        next.preferences = new
        if preferences.rssProcessingEnabled != new.rssProcessingEnabled {
            next.rss?.baselines.removeAll()
            invalidateFeeds()
        }
        if new.options.reserveMiB != preferences.options.reserveMiB { policy.resumeAt = [:] }
        if new.options.schedule != preferences.options.schedule {
            policy.schedule = new.options.schedule.active(at: .now)
            next.alternate = policy.schedule ?? false
        }
        next.alternate = alternate ?? next.alternate
        policy.nextCheck = .now
        let client = try session
        profile = next
        do {
            try persist(requireBackup: switching)
            if switching {
                cancelRequests()
                invalidateFeeds()
                client.cancelPreview()
                fetching = nil
                state.reset = true
            }
            try client.configure(
                new.options(alternate: next.alternate), interface: new.networkInterface,
                blocked: access.status.blocked)
            binding = access
        } catch {
            profile = previous
            try persist()
            throw error
        }
    }
    package func toggleLimits() throws { try update(preferences, alternate: !profile.alternate) }

    @discardableResult
    package func category(_ input: String, folder: String, editing: Bool = false) async throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw EngineFailure.rejected("Enter a category name.") }
        if !folder.isEmpty, let problem = await Destination.inspect(folder).problem {
            throw EngineFailure.rejected(problem)
        }
        _ = try session
        if !editing,
            profile.categories.keys.contains(where: {
                $0.localizedCaseInsensitiveCompare(name) == .orderedSame
            })
        {
            throw EngineFailure.rejected("A category named “\(name)” already exists.")
        }
        let previous = profile.categories[name]
        profile.categories[name] = folder
        do { try persist() } catch {
            profile.categories[name] = previous
            throw error
        }
        return name
    }

    private func cache(_ source: TPSource) throws -> Metadata {
        let token = UUID()
        let files = source.files.map {
            Metadata.File(path: $0.path, length: $0.size, priority: Int($0.priority))
        }
        guard !files.isEmpty else { throw EngineFailure.invalidReply }
        previews[token] = source
        return Metadata(
            token: token, hash: source.identifier,
            info: .init(
                name: source.name,
                length: files.reduce(0) { $0 + $1.length }, files: files))
    }
    package func parse(_ file: URL) throws -> Metadata {
        _ = try session
        guard file.isFileURL,
            (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 64 * 1024 * 1024
        else { throw EngineFailure.rejected("Choose a local .torrent file up to 64 MB.") }
        return try cache(TPSource.parse(Data(contentsOf: file)))
    }
    package func cancelPreview(_ metadata: Metadata) { previews[metadata.token] = nil }

    package func preview(source: String, timeout: Duration = .seconds(60)) async throws -> Metadata {
        guard Addition.accepts(source), let directory else { throw EngineFailure.invalidReply }
        if !source.lowercased().hasPrefix("magnet:") {
            let data = try await fetch(source, limit: 64 * 1024 * 1024)
            try Task.checkCancellation()
            return try cache(TPSource.parse(data))
        }
        try checkNetwork()
        guard !binding.status.blocked else {
            throw EngineFailure.rejected("Resume the selected network interface to preview this magnet.")
        }
        guard fetching == nil else { throw EngineFailure.rejected("A magnet preview is already running.") }
        let id = UUID()
        let item = try TPSource.magnetLink(source)
        let path = directory.appending(path: "Previews/\(id)")
        try session.beginPreview(item, directory: path.path)
        fetching = id
        defer {
            if fetching == id {
                native?.cancelPreview()
                fetching = nil
            }
            try? FileManager.default.removeItem(at: path)
        }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        repeat {
            try Task.checkCancellation()
            guard fetching == id else { throw CancellationError() }
            guard !binding.status.blocked else {
                throw EngineFailure.rejected(
                    "The network interface changed. Try the preview again after resuming.")
            }
            try session.readPreview(item)
            if !item.files.isEmpty { return try cache(item) }
            try await Task.sleep(for: .milliseconds(200))
        } while ContinuousClock.now < deadline
        throw EngineFailure.rejected(
            "No metadata received. Try again later or add the link without a preview.")
    }

    @discardableResult
    package func add(_ input: Addition) async throws -> String {
        var draft = input
        guard draft.valid else { throw EngineFailure.rejected("Check the source and file selection.") }
        if draft.metadata == nil, !draft.link.lowercased().hasPrefix("magnet:") {
            draft.metadata = try await preview(source: draft.link)
        }
        defer { if input.metadata == nil, let metadata = draft.metadata { cancelPreview(metadata) } }
        try await draft.checkStorage()
        try Task.checkCancellation()
        try checkNetwork()
        try validateAdmission(draft)
        let source: TPSource
        if let metadata = draft.metadata {
            guard let cached = previews[metadata.token] else {
                throw EngineFailure.rejected("Preview expired. Reopen this torrent.")
            }
            source = cached
        } else {
            source = try TPSource.magnetLink(draft.link)
        }
        let key = source.identifier
        guard profile.transfers[key] == nil else {
            throw EngineFailure.rejected("This transfer is already in your library.")
        }
        var record = Record(
            name: draft.name, category: draft.category, tags: draft.tags,
            destination: draft.destination, magnet: source.magnet, temporary: draft.temporaryFolder)
        let facts = RuleInput(draft)
        record.origin = facts.source
        record.originLocation = facts.location.isEmpty ? nil : facts.location
        if draft.metadata != nil { record.fileTypes = facts.extensions }
        record.schedule = draft.schedule.enabled ? draft.schedule : nil
        if !draft.completion.empty {
            var plan = draft.completion
            if !plan.folder.isEmpty {
                plan.folder = URL(fileURLWithPath: plan.folder).standardizedFileURL.path
                plan.volumeIDs = DriveIdentity.capture([plan.folder])
            }
            record.completion = plan
        }
        record.volumeIDs = DriveIdentity.capture(record.paths)
        record.manuallyStopped = !draft.start
        record.automaticHold = draft.start ? reasonToPause(record) : nil
        try session.add(
            source, directory: draft.temporaryFolder ?? draft.destination, skipped: IndexSet(draft.skipped),
            stopped: !draft.start || record.automaticHold != nil, sequential: draft.sequential)
        profile.transfers[key] = record
        policy.nextCheck = .now
        let previousEvents = profile.events
        let previousHistory = profile.rss
        do {
            if draft.priority != .normal {
                try session.perform(draft.priority == .high ? .top : .bottom, key: key, value: "", index: 0)
            }
            if !draft.appliedRules.isEmpty {
                recordEvent(
                    facts.name.isEmpty ? key : facts.name,
                    "Applied " + draft.appliedRules.joined(separator: ", "), .ran)
            }
            if draft.rssTicket != nil { profile.rss?.imported.insert(key) }
            try persist()
        } catch {
            profile.rss = previousHistory
            profile.events = previousEvents
            profile.transfers[key] = nil
            try? native?.remove(key, deleteFiles: false)
            throw error
        }
        if let metadata = draft.metadata { cancelPreview(metadata) }
        state.reset = true
        log("Added \(source.name.isEmpty ? key : source.name).")
        return key
    }

    package func perform(_ action: TransferAction, ids: [String]) throws {
        try checkNetwork()
        if binding.status.blocked {
            switch action {
            case .peer, .reannounce:
                throw EngineFailure.rejected("Resume the selected network interface first.")
            default: break
            }
        }
        let client = try session
        state.reset = true
        for id in ids {
            guard var item = profile.transfers[id] else {
                throw EngineFailure.rejected("This transfer has been removed.")
            }
            func run(_ command: TPAction, _ value: String = "", _ index: Int = 0) throws {
                try client.perform(command, key: id, value: value, index: Int32(index))
            }
            switch action {
            case .schedule(let schedule):
                guard schedule.valid else {
                    throw EngineFailure.rejected("Check the schedule times and days.")
                }
                item.schedule = schedule.enabled ? schedule : nil
                policy.nextCheck = .now
            case .start, .force:
                let forced: Bool
                if case .force(let value) = action { forced = value } else { forced = false }
                item.automaticHold = reasonToPause(item, complete: state.rows[id]?.complete == true)
                state.remoteTargets[id] = nil
                item.manuallyStopped = false
                item.forced = forced
                if item.automaticHold != nil { try run(.stop) } else { try run(forced ? .force : .start) }
                policy.nextCheck = .now
            case .stop:
                try run(.stop)
                item.automaticHold = nil
                state.remoteTargets[id] = nil
                item.manuallyStopped = true
                item.forced = false
            case .top: try run(.top)
            case .up: try run(.up)
            case .down: try run(.down)
            case .bottom: try run(.bottom)
            case .recheck: try run(.check)
            case .reannounce: try run(.announce)
            case .sequential: try run(.sequential)
            case .firstLast:
                try run(.firstLast, "", item.firstLast ? 0 : 1)
                item.firstLast.toggle()
            case .move(let path):
                guard state.moving[id] == nil else { throw EngineFailure.rejected("A move is in progress.") }
                try run(.move, path)
                state.moving[id] = path
            case .rename(let name): item.name = name
            case .tags(let tags): item.tags = tags
            case .category(let name): item.category = name
            case .tracker(let url):
                guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
                    ["https", "http", "udp"].contains(scheme), parts.host != nil
                else {
                    throw EngineFailure.rejected("Enter a tracker URL.")
                }
                try run(.tracker, url)
            case .peer(let ip): try run(.peer, ip)
            case .priority(let index, let value): try run(.priority, String(value), index)
            case .limits(let limits): item.limits = limits
            case .remove(let deleteFiles):
                profile.transfers[id] = nil
                do { try persist() } catch {
                    profile.transfers[id] = item
                    throw error
                }
                try client.remove(id, deleteFiles: deleteFiles)
                state.forget(id)
                log("Removed transfer \(id).")
                continue
            }
            profile.transfers[id] = item
        }
        try persist()
        try client.checkpoint(false)
    }
}
