// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import TransferCore

#if !DOCUMENTATION_APP
    @testable import Tideport
#endif

@MainActor
func sampleLibrary(speed: Int = 5_324_800, extraDownloads: Int = 0) throws -> Library {
    let library = Library(
        profile: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), localOnly: true)
    library.ready = true
    library.categories = ["Archives", "Linux", "Media"]
    var rows = [
        ("Fedora Workstation Live", "downloading", 0.73, "Linux", "arm64", 2_150_400_000),
        ("Blender Demo Files", "uploading", 1.0, "Media", "art", 824_000_000),
        ("OpenStreetMap Brazil", "stoppedDL", 0.42, "Archives", "maps", 1_400_000_000),
        ("Debian Network Installer", "stalledUP", 1.0, "Linux", "arm64", 703_000_000),
        ("Field Recordings", "stoppedUP", 1.0, "Media", "audio", 630_000_000),
        ("Public Domain Books", "queuedDL", 0.0, "Archives", "", 510_000_000),
    ]
    for index in 0..<extraDownloads {
        rows.append(("Sample \(index)", "downloading", 0.23, "Linux", "", 100_000_000))
    }
    library.torrents = try rows.enumerated().map { index, item in
        let data: [String: Any] = [
            "name": item.0, "hash": String(repeating: String(index + 1), count: 40), "state": item.1,
            "category": item.3, "tags": item.4, "error": "", "magnetUri": "", "priority": index + 1,
            "progress": item.2, "savePath": "Downloads", "contentPath": "", "size": item.5,
            "dlspeed": item.1 == "downloading" ? speed : 0, "upspeed": index == 1 ? 482000 : 0,
            "ratio": item.2,
            "uploaded": 0, "downloaded": Int(Double(item.5) * item.2), "addedOn": 1_797_700_000 - index,
            "completedOn": item.2 == 1 ? 1_797_701_000 - index : 0,
            "eta": index == 0 ? 109 : 8_640_000, "numSeeds": 14, "numLeechs": 3, "hasMetadata": true,
            "forceStart": false, "seqDl": false, "fLPiecePrio": false,
        ]
        return try JSONDecoder().decode(Torrent.self, from: JSONSerialization.data(withJSONObject: data))
    }
    library.stats = try JSONDecoder().decode(
        TransferStats.self,
        from: Data(
            #"""
            {"dlInfoSpeed":5324800,"upInfoSpeed":482000,"dlInfoData":0,"upInfoData":0,"connectionStatus":"connected","dhtNodes":310}
            """#.utf8))
    let end = Date(timeIntervalSince1970: 1_797_700_000)
    for index in 0...60 {
        let phase = Double(index) * 0.25
        let download = Int64(3_300_000 + 1_400_000 * sin(phase) + 500_000 * cos(phase * 3))
        let upload = Int64(780_000 + 340_000 * cos(phase * 1.6))
        let sample = try JSONDecoder().decode(
            TransferStats.self,
            from: JSONSerialization.data(
                withJSONObject: [
                    "dlInfoSpeed": download, "upInfoSpeed": upload, "dlInfoData": 0, "upInfoData": 0,
                    "connectionStatus": "connected", "dhtNodes": 310,
                ] as [String: Any]))
        library.recordSpeed(sample, at: end.addingTimeInterval(Double(index - 60)))
    }
    if let stats = library.stats { library.recordSpeed(stats, at: end) }
    return library
}

func makeSampleRules() -> (DownloadRule, DownloadRule) {
    var rule = DownloadRule()
    rule.name = "Linux releases"
    rule.source = .rss
    rule.enabled = true
    rule.autoDownload = true
    rule.category = "Linux"
    rule.tags = "arm64"
    rule.conditions[0].value = "Fedora"
    var exclude = Condition()
    exclude.value = "beta"
    exclude.exclude = true
    rule.conditions.append(exclude)
    var smart = DownloadRule(smart: true)
    smart.name = "Large downloads"
    smart.conditions[0].field = .larger
    smart.conditions[0].value = "1024"
    return (rule, smart)
}
