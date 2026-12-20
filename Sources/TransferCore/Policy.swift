// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import TorrentBridge

package struct SpeedSchedule: Codable, Equatable, Sendable {
    package init() {}
    package var enabled = false
    package var weekdays = Set(1...7)
    package var start = 9 * 60
    package var end = 18 * 60
    package var valid: Bool {
        !enabled
            || (!weekdays.isEmpty && weekdays.isSubset(of: Set(1...7)) && (0..<1440).contains(start)
                && (0..<1440).contains(end) && start != end)
    }

    package func active(at date: Date, calendar: Calendar = .current) -> Bool? {
        guard enabled, valid else { return nil }
        let today = calendar.component(.weekday, from: date)
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        if start < end { return weekdays.contains(today) && (start..<end).contains(minute) }
        let yesterday = today == 1 ? 7 : today - 1
        return (minute >= start && weekdays.contains(today)) || (minute < end && weekdays.contains(yesterday))
    }
}

package struct IntegrationOptions: Codable, Equatable, Sendable {
    package init() {}
    package var schedule = SpeedSchedule()
    package var onBattery = false
    package var preventSleep = false
    package var notifyCompletion = false
    package var notifyErrors = false
    package var notifyStorage = false
    package var dockProgress = true
    package var dockCount = true
    package var reserveMiB = 512
    package var notifications: Bool { notifyCompletion || notifyErrors || notifyStorage }
}

struct PolicyState {
    var onBattery = false
    var nextCheck = ContinuousClock.now
    var schedule: Bool?
    var resumeAt = [String: Int64]()
    var notices = Set<String>()
}

extension Engine {
    package func powerChanged(onBattery: Bool) {
        guard policy.onBattery != onBattery else { return }
        policy.onBattery = onBattery
        policy.nextCheck = .now
    }

    static func freeSpace(_ path: String) -> Int64? {
        var url = URL(fileURLWithPath: path).standardizedFileURL
        while !FileManager.default.fileExists(atPath: url.path) {
            if url.path == "/" || url.deletingLastPathComponent().path == "/Volumes" { return nil }
            url.deleteLastPathComponent()
        }
        return
            (try? FileManager.default.attributesOfFileSystem(forPath: url.path)[.systemFreeSize] as? NSNumber)?
            .int64Value
    }

    func reasonToPause(_ item: Record, complete: Bool = false) -> String? {
        if !DriveIdentity.available(item) { return "Waiting for drive" }
        if !complete {
            let reserve = Int64(preferences.options.reserveMiB) * 1_048_576
            if item.paths.contains(where: { (Self.freeSpace($0) ?? 0) < reserve }) { return "Low disk space" }
        }
        if preferences.options.onBattery && policy.onBattery { return "On battery" }
        return scheduleHold(item, complete: complete, at: .now)
    }

    func applySchedule(at date: Date) throws {
        let scheduled = preferences.options.schedule.active(at: date)
        guard let scheduled, policy.schedule != scheduled else { return }
        if profile.alternate != scheduled { try update(preferences, alternate: scheduled) }
        policy.schedule = scheduled
    }

    func scheduleHold(_ item: Record, complete: Bool, at date: Date) -> String? {
        guard !complete, let schedule = item.schedule else { return nil }
        let held =
            automation.paused ? item.automaticHold == "Outside schedule" : schedule.active(at: date) == false
        return held ? "Outside schedule" : nil
    }

    func protectStorage(at now: Date = .now, free: (String) -> Int64? = Engine.freeSpace) throws {
        let client = try session
        let options = preferences.options
        let reserve = Int64(options.reserveMiB) * 1_048_576
        var rates = [String: Int64]()
        for row in state.rows.values where row.dlspeed > 0 {
            let path = row.downloadPath ?? row.savePath
            rates[DriveIdentity.volume(path) ?? "/", default: 0] += row.dlspeed
        }
        var cache = [String: Int64]()
        var resumeAt = [String: Int64]()
        var notices = Set<String>()
        var changed = false
        for (id, row) in state.rows {
            guard var item = profile.transfers[id], !row.failed, row.state != "moving",
                !row.stopped || item.automaticHold != nil
            else { continue }
            var reason: String?
            if !DriveIdentity.available(item) {
                reason = "Waiting for drive"
            } else if !row.complete {
                for path in item.paths {
                    let available = cache[path] ?? free(path) ?? 0
                    cache[path] = available
                    // Leave a cushion for data in flight between samples. Retain it while paused.
                    let rate = rates[DriveIdentity.volume(path) ?? "/"] ?? 0
                    let threshold = max(reserve, rate * 8)
                    let limit = max(policy.resumeAt[path] ?? 0, threshold)
                    if available < limit {
                        reason = "Low disk space"
                        resumeAt[path] = max(limit, threshold + 128 * 1_048_576)
                    }
                    if available < max(limit, threshold * 2) { notices.insert(path) }
                }
            }
            if reason == nil, options.onBattery && policy.onBattery { reason = "On battery" }
            if reason == nil { reason = scheduleHold(item, complete: row.complete, at: now) }
            if reason != item.automaticHold,
                reason == "Outside schedule" || item.automaticHold == "Outside schedule"
            {
                recordEvent(row.name, reason ?? "Schedule opened", .ran)
            }
            if let reason {
                if !row.stopped { try client.perform(.stop, key: id, value: "", index: 0) }
                if item.automaticHold != reason || !row.stopped {
                    item.automaticHold = reason
                    changed = true
                }
            } else if item.automaticHold != nil {
                if item.manuallyStopped != true {
                    try client.perform(item.forced ? .force : .start, key: id, value: "", index: 0)
                }
                item.automaticHold = nil
                changed = true
            }
            if profile.transfers[id]?.automaticHold != item.automaticHold { profile.transfers[id] = item }
        }
        policy.resumeAt = resumeAt
        policy.notices = notices
        if changed {
            state.reset = true
            try persist()
            try client.checkpoint(false)
        }
    }
}
