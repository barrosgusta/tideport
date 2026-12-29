// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

package struct LibraryPaths: Sendable {
    // Unbundled SwiftPM runs and new test hosts must never open the installed library.
    package static let current = Self(bundleID: Bundle.main.bundleIdentifier)
    package let profile: URL
    package let downloads: URL

    package init(bundleID: String?) {
        let name = bundleID == "io.github.barrosgusta.Tideport" ? "Tideport" : "Tideport Dev"
        profile = URL.applicationSupportDirectory.appending(path: name)
        downloads = URL.downloadsDirectory.appending(path: name)
    }
}
