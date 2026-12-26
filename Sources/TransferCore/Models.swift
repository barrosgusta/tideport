// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

package func bytes(_ count: Int64) -> String {
    count <= 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
}

package func rate(_ count: Int64) -> String { bytes(count) + "/s" }

package struct Torrent: Decodable, Identifiable, Equatable {
    package let hash, name, state, category, tags, savePath, contentPath, magnetUri, error: String
    package let size, dlspeed, upspeed, uploaded, downloaded, addedOn, eta: Int64
    package let numSeeds, numLeechs, priority: Int
    package let progress, ratio: Double
    package let forceStart, seqDl, fLPiecePrio, hasMetadata: Bool

    package let downloadPath: String?
    package let ratioLimit: Double?
    package let seedingTimeLimit, inactiveSeedingTimeLimit: Int?
    package let shareLimitsMode, shareLimitAction: String?

    package var remoteTarget: RemoteTarget?
    package var origin: ImportSource?
    package var originLocation: String?
    package var lastActive: Int64?
    package var completedOn: Int64?
    package var fileTypes: Set<String>?
    package var schedule: SpeedSchedule?
    package var ruleNotification: Bool?
    package var id: String { hash }
    package var tagNames: [String] {
        tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    package var stopped: Bool { state.hasPrefix("stopped") }
    package var failed: Bool { state == "error" || state == "missingFiles" }
    package var complete: Bool { hasMetadata && progress >= 1 }
    package var status: String {
        switch state {
        case "error": "Error"
        case "missingFiles": "Missing files"
        case "metaDL", "forcedMetaDL": "Getting metadata"
        case "stoppedUP": "Completed"
        case "stoppedDL": "Stopped"
        case "uploading", "forcedUP", "stalledUP": "Seeding"
        case "downloading", "forcedDL": "Downloading"
        case "stalledDL": "Stalled"
        case "queuedDL", "queuedUP": "Queued"
        case "checkingDL", "checkingUP", "checkingResumeData": "Checking"
        case "moving": "Moving"
        case "networkHold": "Network paused"
        default: state
        }
    }

    package var remaining: String {
        guard !complete && !stopped && (1..<8_640_000).contains(eta) else { return "—" }
        return Duration.seconds(eta).formatted(
            .units(
                allowed: [.days, .hours, .minutes, .seconds],
                width: .narrow, maximumUnitCount: 2))
    }
}

package enum StatusFilter: String, CaseIterable, Identifiable, Hashable {
    case all = "All Transfers"
    case downloading = "Downloading"
    case seeding = "Seeding"
    case completed = "Completed"
    case active = "Active"
    case stopped = "Stopped"
    case errors = "Errors"
    package var id: Self { self }
    package var symbol: String {
        switch self {
        case .all: "tray.2"
        case .downloading: "arrow.down.circle"
        case .seeding: "arrow.up.circle"
        case .completed: "checkmark.circle"
        case .active: "waveform.path.ecg"
        case .stopped: "stop.circle"
        case .errors: "exclamationmark.triangle"
        }
    }
    package func includes(_ torrent: Torrent) -> Bool {
        switch self {
        case .all: true
        case .downloading:
            !torrent.stopped && (torrent.state.hasSuffix("DL") || torrent.state == "downloading")
        case .seeding: torrent.status == "Seeding"
        case .completed: torrent.complete
        case .active: torrent.dlspeed > 0 || torrent.upspeed > 0
        case .stopped: torrent.stopped
        case .errors: torrent.failed
        }
    }
}

package enum SectionChoice: Hashable {
    case transfers(StatusFilter)
    case category(String)
    case tag(String)
    case smart(UUID, String)
    case feeds, log, recovery, automation
    package var title: String {
        switch self {
        case .transfers(let filter): filter.rawValue
        case .category(let name), .tag(let name): name
        case .smart(_, let name): name
        case .automation: "Automation"
        case .feeds: "RSS Feeds"
        case .log: "Execution Log"
        case .recovery: "Recovery"
        }
    }
    package func includes(_ torrent: Torrent) -> Bool {
        switch self {
        case .transfers(let filter): filter.includes(torrent)
        case .category(let name): torrent.category == name
        case .tag(let name): torrent.tagNames.contains(name)
        default: false
        }
    }
}

package struct TransferStats: Decodable, Equatable {
    package let dlInfoSpeed, upInfoSpeed, dlInfoData, upInfoData: Int64
    package let connectionStatus: String
    package let dhtNodes: Int
}

package struct Preferences: Codable, Equatable {
    // Optional storage keeps 0.4 libraries decodable.
    package var networkInterface: String?
    private var interval: Int?
    package var rssMinutes: Int {
        get { interval ?? 15 }
        set { interval = min(1440, max(5, newValue)) }
    }
    private var integration: IntegrationOptions? = nil
    package var options: IntegrationOptions {
        get { integration ?? IntegrationOptions() }
        set { integration = newValue }
    }
    package var tempPath: String
    package var tempPathEnabled: Bool
    package var savePath: String
    package var addStoppedEnabled, addToTopOfQueue, preallocateAll: Bool
    package var listenPort, maxConnec, maxConnecPerTorrent: Int
    package var upnp, dht, pex, lsd, rssProcessingEnabled: Bool
    package var dlLimit, upLimit, altDlLimit, altUpLimit: Int
    package var queueingEnabled: Bool
    package var maxActiveDownloads, maxActiveUploads, maxActiveTorrents: Int

    static var defaults: Self {
        let path = URL.downloadsDirectory.appending(path: "Tideport").path
        return Self(
            tempPath: path + "/Incomplete", tempPathEnabled: false, savePath: path,
            addStoppedEnabled: false, addToTopOfQueue: false, preallocateAll: false,
            listenPort: Int.random(in: 49152...65535), maxConnec: 500, maxConnecPerTorrent: 100,
            upnp: true, dht: true, pex: true, lsd: false, rssProcessingEnabled: false,
            dlLimit: 0, upLimit: 0, altDlLimit: 1024 * 1024, altUpLimit: 256 * 1024,
            queueingEnabled: true, maxActiveDownloads: 5, maxActiveUploads: 5, maxActiveTorrents: 10)
    }

    func options(alternate: Bool) -> [String: NSNumber] {
        [
            "port": NSNumber(value: listenPort), "connections": NSNumber(value: maxConnec),
            "perTorrent": NSNumber(value: maxConnecPerTorrent),
            "preallocate": NSNumber(value: preallocateAll),
            "upnp": NSNumber(value: upnp), "pex": NSNumber(value: pex), "dht": NSNumber(value: dht),
            "lsd": NSNumber(value: lsd),
            "top": NSNumber(value: addToTopOfQueue),
            "down": NSNumber(value: alternate ? altDlLimit : dlLimit),
            "up": NSNumber(value: alternate ? altUpLimit : upLimit),
            "downloads": NSNumber(value: queueingEnabled ? maxActiveDownloads : -1),
            "seeds": NSNumber(value: queueingEnabled ? maxActiveUploads : -1),
            "active": NSNumber(value: queueingEnabled ? maxActiveTorrents : -1),
        ]
    }
}

package struct TorrentFile: Decodable, Identifiable {
    package let index, priority: Int
    package let name: String
    package let size: Int64
    package let progress: Double
    package var id: Int { index }
}

package struct Tracker: Decodable, Identifiable {
    package let url, msg: String
    package let status, numPeers, numSeeds: Int
    package var id: String { url }
    package var label: String {
        switch status {
        case 0: "Disabled"
        case 1: "Waiting"
        case 2: "Working"
        case 3: "Updating"
        case 4: "Error"
        default: "Unknown"
        }
    }
}

package struct Peer: Decodable {
    package let client: String
    package let progress: Double
    package let dlSpeed, upSpeed: Int64
    package let country: String?
}

package struct Metadata: Sendable {
    let token: UUID
    package let hash: String
    package let info: Info
    package struct Info: Decodable {
        package let name: String
        package let length: Int64
        package let files: [File]
    }
    package struct File: Decodable {
        package let path: String
        package let length: Int64
        package let priority: Int?
    }
}

package struct LogEntry: Decodable, Identifiable {
    package let id, type: Int
    package let timestamp: Int64
    package let message: String
}

package struct Feed: Decodable {
    package let url: String
    package let hasError: Bool
    package let articles: [Article]
    package struct Article: Decodable {
        package let title, id, torrentURL, link, date: String?
        package let isRead: Bool?
        package var enclosure: Bool?
    }
}
