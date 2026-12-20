// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import IOKit.ps
import TransferCore
import UserNotifications

struct DockSummary: Equatable {
    let count: Int
    let progress: Double?
    let receiving: Bool

    init(_ rows: [Torrent], holds: [String: String]) {
        let active = rows.filter {
            !$0.complete && !$0.stopped && !$0.failed && holds[$0.id] == nil
                && $0.state != "networkHold" && !$0.state.hasPrefix("queued")
                && !$0.state.hasPrefix("checking")
        }
        count = active.count
        let total = active.reduce(0.0) { $0 + Double($1.size) }
        let done = active.reduce(0.0) { $0 + Double($1.size) * $1.progress }
        progress = total > 0 ? min(1, max(0, done / total)) : nil
        receiving = active.contains { $0.dlspeed > 0 || $0.state == "downloading" }
    }
}

enum TransferEvent: Equatable {
    case completed(String, String)
    case failed(String, String)
    case storage(String)
}

struct EventTracker {
    private var last = [String: Torrent]()
    private var previousWarnings = Set<String>()
    private var initialized = false
    private var completing = Set<String>()
    mutating func update(_ rows: [Torrent], lowSpace: Set<String>) -> [TransferEvent] {
        var events = lowSpace.subtracting(previousWarnings).sorted().map(TransferEvent.storage)
        previousWarnings = lowSpace
        for row in rows where initialized {
            let previous = last[row.id]
            if row.failed {
                completing.remove(row.id)
                if previous?.failed != true { events.append(.failed(row.id, row.name)) }
            } else if row.complete, !row.state.hasPrefix("checking") {
                // Notify after a completed download reaches the destination. A manual
                // move of an already finished torrent must not trigger another banner.
                if let previous, !previous.complete, !previous.stopped, !previous.failed,
                    !previous.state.hasPrefix("checking")
                {
                    completing.insert(row.id)
                }
                if row.state != "moving", completing.remove(row.id) != nil, row.ruleNotification != true {
                    events.append(.completed(row.id, row.name))
                }
            }
        }
        initialized = true
        last = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        completing.formIntersection(last.keys)
        return events
    }
}

@MainActor final class DesktopIntegration {
    private let enabled: Bool
    private var events = EventTracker()
    private var activity: NSObjectProtocol?
    private var display: DockSummary?
    private var tile: DockProgress?
    private var previousOptions: IntegrationOptions?
    init(enabled: Bool) { self.enabled = enabled }

    var onBattery: Bool {
        guard enabled, let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let kind = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return false }
        return kind as String == kIOPSBatteryPowerValue
    }

    func apply(
        torrents: [Torrent], lowSpace: Set<String>, holds: [String: String], options: IntegrationOptions
    ) {
        guard enabled else { return }
        for event in events.update(torrents, lowSpace: lowSpace) { notify(event, options: options) }
        let summary = DockSummary(torrents, holds: holds)
        guard display != summary || previousOptions != options else { return }
        display = summary
        previousOptions = options
        if options.preventSleep && summary.receiving {
            if activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleSystemSleepDisabled],
                    reason: "Tideport is downloading files")
            }
        } else {
            endActivity()
        }

        let dock = NSApp.dockTile
        dock.badgeLabel = options.dockCount && summary.count > 0 ? String(summary.count) : nil
        if options.dockProgress, let progress = summary.progress {
            let view = tile ?? DockProgress(frame: NSRect(origin: .zero, size: dock.size))
            tile = view
            view.progress = progress
            if dock.contentView !== view { dock.contentView = view }
        } else {
            dock.contentView = nil
        }
        dock.display()
    }
    private func endActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
    func stop() {
        guard enabled else { return }
        endActivity()
        events = EventTracker()
        display = nil
        NSApp.dockTile.contentView = nil
        NSApp.dockTile.badgeLabel = nil
        NSApp.dockTile.display()
    }

    static var bundled: Bool { Bundle.main.bundleIdentifier == "io.github.barrosgusta.Tideport" }
    static let revealAction = "REVEAL_TRANSFER"
    static let finishedCategory = "TRANSFER_COMPLETE"
    static func registerNotifications(delegate: UNUserNotificationCenterDelegate) {
        guard bundled else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        let action = UNNotificationAction(
            identifier: revealAction, title: "Show in Finder", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: finishedCategory,
                actions: [action], intentIdentifiers: [])
        ])
    }
    func complete(_ event: CompletionEvent) {
        guard enabled else { return }
        if event.plan.reveal { event.row.reveal() }
        if event.plan.notify {
            var options = IntegrationOptions()
            options.notifyCompletion = true
            notify(.completed(event.row.id, event.row.name), options: options)
        }
    }
    private func notify(_ event: TransferEvent, options: IntegrationOptions) {
        guard Self.bundled, options.notifications else { return }
        let content = UNMutableNotificationContent()
        let identifier: String
        switch event {
        case .completed(let id, let name):
            guard options.notifyCompletion else { return }
            content.title = "Download Complete"
            content.body = name
            content.categoryIdentifier = Self.finishedCategory
            content.userInfo = ["id": id]
            identifier = "complete-" + id
        case .failed(let id, let name):
            guard options.notifyErrors else { return }
            content.title = "Transfer Failed"
            content.body = name
            content.userInfo = ["id": id]
            identifier = "error-" + id
        case .storage(let path):
            guard options.notifyStorage else { return }
            content.title = "Low Disk Space"
            content.body = "Free up space for downloads in \(URL(fileURLWithPath:path).lastPathComponent)."
            identifier = "storage"
        }
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        ) { error in
            if let error {
                NSLog("Could not deliver a transfer notification: %@", error.localizedDescription)
            }
        }
    }
}

@MainActor private final class DockProgress: NSView {
    var progress = 0.0
    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage.draw(in: bounds)
        let bar = NSRect(
            x: bounds.width * 0.13, y: bounds.height * 0.065, width: bounds.width * 0.74,
            height: bounds.height * 0.10)
        let radius = bar.height / 2
        NSColor.black.withAlphaComponent(0.77).setFill()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
        var fill = bar.insetBy(dx: bar.height * 0.15, dy: bar.height * 0.15)
        fill.size.width *= progress
        NSColor.systemCyan.setFill()
        NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
    }
}
