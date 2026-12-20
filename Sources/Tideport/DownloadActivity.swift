// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

// Only display values cross into WidgetKit. Keep URLs, paths and hashes in the app.
struct DownloadActivityState: Codable, Hashable, Sendable {
    struct Row: Codable, Hashable, Sendable {
        let name: String
        let percent: Int
        let detail: String
    }

    let rows: [Row]
    let count: Int
    let percent: Int
    let privateMode: Bool
}

#if canImport(ActivityKit) && compiler(>=6.4.3)
    import ActivityKit

    @available(macOS 27.3, *)
    struct DownloadAttributes: ActivityAttributes {
        typealias ContentState = DownloadActivityState
    }
#endif
