// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

package struct AutomationEvent: Codable, Equatable, Identifiable, Sendable {
    package enum Result: String, Codable, Sendable {
        case ran = "Ran"
        case skipped = "Skipped"
        case failed = "Failed"
    }
    package var id = UUID()
    package var date = Date.now
    package let title, detail: String
    package let result: Result
}

package struct CompletionEvent: Sendable {
    package let row: Torrent
    package let plan: CompletionPlan
}

extension Engine {
    package var automation: Automation { profile.automation ?? Automation() }

    package func setAutomation(_ value: Automation) throws {
        _ = try session
        guard value.rules.allSatisfy(\.valid), Set(value.rules.map(\.id)).count == value.rules.count else {
            throw EngineFailure.rejected("Check your rule names, conditions and actions.")
        }
        let previous = profile
        let refresh =
            automation.paused != value.paused
            || automation.actions.filter(\.autoDownload) != value.actions.filter(\.autoDownload)
        profile.automation = value
        if refresh { profile.rss?.baselines.removeAll() }
        do { try persist() } catch {
            profile = previous
            throw error
        }
        if refresh || previous.automation?.actions != value.actions { invalidateFeeds() }
        policy.nextCheck = .now
    }

    func recordEvent(_ title: String, _ detail: String, _ result: AutomationEvent.Result) {
        let event = AutomationEvent(
            title: String(title.prefix(256)), detail: String(detail.prefix(512)), result: result)
        if profile.events == nil { profile.events = [] }
        profile.events?.insert(event, at: 0)
        if (profile.events?.count ?? 0) > 300 { profile.events?.removeLast() }
    }

    package func importEvent(_ title: String, detail: String, result: AutomationEvent.Result) throws {
        _ = try session
        if result == .failed, let last = profile.events?.first,
            last.title == title, last.detail == detail, last.date.timeIntervalSinceNow > -600
        {
            return
        }
        recordEvent(title, detail, result)
        try persist()
    }

    // Recheck after any suspended storage or metadata operation, immediately before adding.
    func validateAdmission(_ draft: Addition) throws {
        _ = try session
        guard draft.schedule.valid else { throw EngineFailure.rejected("Check the download schedule.") }
        if automation.paused && (draft.origin == .watched || !draft.appliedRules.isEmpty) {
            throw EngineFailure.rejected("Automation is paused. Review the transfer before adding it.")
        }
        if draft.origin == .watched || draft.rssTicket != nil, let files = draft.metadata?.info.files {
            // Never start unattended writes over an existing download or a link to another folder.
            let roots = Set(files.map { $0.path.split(separator: "/").first.map(String.init) ?? "" })
            let manager = FileManager.default
            let base = draft.temporaryFolder ?? draft.destination
            for name in roots {
                let target = URL(fileURLWithPath: base, isDirectory: true).appending(path: name)
                if name.isEmpty || manager.fileExists(atPath: target.path)
                    || (try? manager.destinationOfSymbolicLink(atPath: target.path)) != nil
                {
                    throw EngineFailure.rejected(
                        "Existing files at destination. Review this torrent manually.")
                }
            }
        }
        if let ticket = draft.rssTicket {
            guard ticket == feedGeneration, preferences.rssProcessingEnabled,
                !(preferences.options.onBattery && policy.onBattery),
                profile.subscriptions[draft.originLocation] != nil, !automation.paused,
                automation.matching(RuleInput(draft)).contains(where: \.autoDownload)
            else { throw CancellationError() }
        }
    }

    // Run once after the incomplete-folder move, including across a restart or automation pause.
    func completeActions() throws -> [CompletionEvent] {
        guard !automation.paused else { return [] }
        var events = [CompletionEvent]()
        var changed = false
        for (id, row) in state.rows {
            guard var item = profile.transfers[id], var plan = item.completion,
                row.complete, !row.state.hasPrefix("checking"), state.moving[id] == nil,
                !row.failed, item.temporary == nil || item.temporary == item.destination,
                DriveIdentity.available(item), !(preferences.options.onBattery && policy.onBattery)
            else { continue }
            if row.downloaded == 0 {
                recordEvent(row.name, "Already present on disk", .skipped)
            } else if !plan.folder.isEmpty && plan.folder != item.destination {
                let target = plan.folder
                let reserve = Int64(preferences.options.reserveMiB) * 1_048_576
                let current = DriveIdentity.capture([target])
                guard plan.volumeIDs?.allSatisfy({ current[$0.key] == $0.value }) != false,
                    let free = Self.freeSpace(target), free >= reserve,
                    DriveIdentity.volume(target) == DriveIdentity.volume(item.destination)
                        || free - reserve >= row.size
                else {
                    if state.waitingForMove.insert(id).inserted {
                        recordEvent(
                            row.name, "Move deferred until the drive and free space are available", .skipped)
                        changed = true
                    }
                    continue
                }
                do {
                    try session.perform(.move, key: id, value: target, index: 0)
                    state.moving[id] = target
                    state.reset = true
                    continue
                } catch {
                    recordEvent(row.name, error.localizedDescription, .failed)
                }
            } else {
                if !plan.folder.isEmpty { recordEvent(row.name, "Reached completion folder", .ran) }
                plan.folder = ""
                if plan.notify || plan.reveal {
                    events.append(CompletionEvent(row: row, plan: plan))
                    recordEvent(
                        row.name,
                        [plan.notify ? "Notify" : nil, plan.reveal ? "Show in Finder" : nil]
                            .compactMap { $0 }.joined(separator: " · "), .ran)
                }
            }
            state.waitingForMove.remove(id)
            item.completion = nil
            profile.transfers[id] = item
            changed = true
        }
        if changed { try persist() }
        return events
    }
}
