// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

// Only display values and opaque action tokens cross into WidgetKit.
struct DownloadActivityState: Codable, Hashable, Sendable {
    struct Row: Codable, Hashable, Sendable {
        let name: String
        let percent: Int
        let detail: String
        var paused: Bool?
        var token: String?

        var action: String { paused == true ? "Resume" : "Pause" }
        var accessibilitySummary: String { "\(name), \(percent) percent, \(detail)" }
    }

    var rows: [Row]
    let count: Int
    let percent: Int
    let privateMode: Bool
    var outcome: String?

    var title: String { count == 1 ? "1 download" : "\(count) downloads" }
    var additionalCount: Int { max(0, count - rows.count) }
    var cardTitle: String { additionalCount > 0 ? "\(rows.count) of \(title)" : title }
    var summary: String { outcome ?? "\(title), \(percent) percent" }

    static func final(completed: Bool) -> Self {
        Self(
            rows: [], count: 0, percent: completed ? 100 : 0, privateMode: true,
            outcome: completed ? "Downloads complete" : "Download activity ended")
    }
}

// Ad hoc builds can't register background actions with the system's intent service.
// Live Activity links hand a single, opaque control back to this running app.
enum DownloadLink {
    static let scheme = scheme(for: Bundle.main.bundleIdentifier)

    // This file is compiled into both the host and its standalone WidgetKit extension.
    static func scheme(for bundleID: String?) -> String {
        switch bundleID {
        case "io.github.barrosgusta.Tideport", "io.github.barrosgusta.Tideport.Activity":
            "tideport-activity"
        default: "tideport-dev-activity"
        }
    }

    enum Destination: String { case download, show }

    static func url(_ token: String, destination: Destination = .download) -> URL? {
        guard let id = UUID(uuidString: token) else { return nil }
        return URL(string: "\(scheme)://\(destination.rawValue)/\(id.uuidString)")
    }

    static func token(_ link: URL, destination: Destination = .download) -> String? {
        let token = link.lastPathComponent
        guard url(token, destination: destination)?.absoluteString == link.absoluteString else { return nil }
        return token
    }
}

#if canImport(ActivityKit) && compiler(>=6.4.3)
    import ActivityKit
    import AppIntents

    @available(macOS 27.3, *)
    struct DownloadAttributes: ActivityAttributes {
        typealias ContentState = DownloadActivityState
    }

    @available(macOS 27.3, *)
    struct ControlDownloadIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Pause or Resume a Tideport Download"
        static let isDiscoverable = false
        static let allowedExecutionTargets: IntentExecutionTargets = .main
        static let supportedModes: IntentModes = .background

        @Parameter(title: "Download control") var token: String

        init() {}
        init(token: String) { self.token = token }

        // Installed only by the host app. An old activity cannot start a transfer
        // after the app quits or a new session takes over.
        @MainActor static var handle: ((String) async throws -> Void)?

        @MainActor func perform() async throws -> some IntentResult {
            guard let handle = Self.handle else { throw CancellationError() }
            try await handle(token)
            return .result()
        }
    }
#endif
