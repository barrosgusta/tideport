// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

package enum ImportSource: String, Codable, CaseIterable, Sendable {
    case any = "Any source"
    case manual = "Torrent file or URL"
    case magnet = "Magnet link"
    case watched = "Watched folder"
    case rss = "RSS feed"
}

package struct RuleInput: Sendable {
    package var source: ImportSource
    package var location: String
    package var name: String
    var extensions: Set<String>
    var size: Int64?
    var row: Torrent?

    package init(_ row: Torrent) {
        self.row = row
        source = row.origin ?? .any
        location = row.originLocation ?? ""
        name = row.name
        size = row.hasMetadata ? row.size : nil
        extensions = row.fileTypes ?? Self.types([row.name])
    }

    package init(_ draft: Addition) {
        source = draft.origin ?? (draft.link.lowercased().hasPrefix("magnet:") ? .magnet : .manual)
        location = draft.originLocation
        let display = URLComponents(string: draft.link)?.queryItems?.first { $0.name == "dn" }?.value
        name =
            draft.articleTitle ?? draft.metadata?.info.name ?? display
            ?? draft.file?.deletingPathExtension().lastPathComponent ?? ""
        size = draft.metadata?.info.length
        extensions = Self.types(draft.metadata?.info.files.map(\.path) ?? [name])
    }

    static func types(_ paths: [String]) -> Set<String> {
        Set(paths.lazy.map { ($0 as NSString).pathExtension.lowercased() }.filter { !$0.isEmpty })
    }
}

package struct Condition: Codable, Equatable, Identifiable, Sendable {
    package enum Field: String, Codable, CaseIterable, Sendable {
        case name = "Name contains"
        case type = "File extension"
        case larger = "Size above MiB"
        case smaller = "Size below MiB"
        case category = "Category is"
        case tag = "Has tag"
        case status = "Status is"
        case recent = "Added within days"
        case inactive = "Inactive for days"
        case ratio = "Ratio below"

        package var libraryOnly: Bool {
            ![.name, .type, .larger, .smaller].contains(self)
        }
        package var numeric: Bool { [.larger, .smaller, .recent, .inactive, .ratio].contains(self) }
    }
    package var id = UUID()
    package var field: Field = .name
    package var exclude = false
    package var value = ""
    package init() {}
    private var text: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var number: Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }
    package var valid: Bool {
        if field.numeric { return number.map { $0.isFinite && $0 >= 0 } ?? false }
        if field == .status { return StatusFilter(rawValue: text) != nil }
        return !text.isEmpty
    }

    // Unknown metadata must never satisfy a negative condition.
    func matches(_ input: RuleInput, now: Date) -> Bool {
        guard valid else { return false }
        let result: Bool
        let threshold = number ?? 0
        switch field {
        case .name:
            guard !input.name.isEmpty else { return false }
            result = input.name.localizedCaseInsensitiveContains(text)
        case .type:
            guard !input.extensions.isEmpty || input.size != nil else { return false }
            result = input.extensions.contains(String(text.lowercased().drop(while: { $0 == "." })))
        case .larger, .smaller:
            guard let size = input.size else { return false }
            let mib = Double(size) / 1_048_576
            result = field == .larger ? mib > threshold : mib < threshold
        default:
            guard let row = input.row else { return false }
            switch field {
            case .category: result = row.category.localizedCaseInsensitiveCompare(text) == .orderedSame
            case .tag:
                result = row.tagNames.contains { $0.localizedCaseInsensitiveCompare(text) == .orderedSame }
            case .status: result = StatusFilter(rawValue: text)?.includes(row) == true
            case .recent: result = now.timeIntervalSince1970 - Double(row.addedOn) <= threshold * 86400
            case .inactive:
                result =
                    row.dlspeed == 0 && row.upspeed == 0
                    && now.timeIntervalSince1970 - Double(row.lastActive ?? row.addedOn) >= threshold * 86400
            case .ratio: result = row.ratio < threshold
            default: return false
            }
        }
        return exclude != result
    }
}

package enum QueuePlacement: String, Codable, CaseIterable, Sendable {
    case normal = "Default priority"
    case high = "Top of queue"
    case low = "Bottom of queue"
}

package struct CompletionPlan: Codable, Equatable, Sendable {
    package var notify = false
    package var reveal = false
    package var folder = ""
    var volumeIDs: [String: String]?
    package var empty: Bool { !notify && !reveal && folder.isEmpty }
}

package struct DownloadRule: Codable, Equatable, Identifiable, Sendable {
    package var id = UUID()
    package var name = ""
    package var smart = false
    package var enabled = false
    package var source: ImportSource = .any
    package var location = ""
    package var matchAll = true
    package var conditions = [Condition()]
    package var autoDownload = false
    package var category = ""
    package var destination = ""
    package var tags = ""
    package var priority: QueuePlacement = .normal
    package var schedule = SpeedSchedule()
    package var completion = CompletionPlan()
    package init(smart: Bool = false) { self.smart = smart }

    package var valid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            conditions.allSatisfy({ $0.valid && (smart || !$0.field.libraryOnly) }),
            !conditions.isEmpty || source != .any
        else { return false }
        if smart { return true }
        return (!autoDownload || source == .rss) && schedule.valid
            && [destination, completion.folder].allSatisfy { $0.isEmpty || $0.hasPrefix("/") }
            && (autoDownload || !category.isEmpty || !destination.isEmpty || !tags.isEmpty
                || priority != .normal || schedule.enabled || !completion.empty)
    }

    package func matches(_ input: RuleInput, now: Date = .now) -> Bool {
        guard source == .any || source == input.source,
            location.isEmpty || location == input.location,
            !conditions.isEmpty || source != .any
        else { return false }
        if conditions.isEmpty { return true }
        // An exclusion always vetoes a match, even when only one inclusion is required.
        if matchAll { return conditions.allSatisfy { $0.matches(input, now: now) } }
        let included = conditions.filter { !$0.exclude }
        return conditions.allSatisfy { !$0.exclude || $0.matches(input, now: now) }
            && (included.isEmpty || included.contains { $0.matches(input, now: now) })
    }

    package var summary: String {
        var parts = [source.rawValue]
        if !location.isEmpty {
            parts.append(
                source == .rss
                    ? URL(string: location)?.host ?? "Feed" : (location as NSString).lastPathComponent)
        }
        if smart, let first = conditions.first {
            parts.append((first.exclude ? "Exclude · " : "") + first.field.rawValue + " " + first.value)
            if conditions.count > 1 { parts.append("+\(conditions.count - 1) more") }
        }
        if !destination.isEmpty { parts.append((destination as NSString).lastPathComponent) }
        if autoDownload { parts.append("Auto-download") }
        if !category.isEmpty { parts.append(category) }
        if !tags.isEmpty { parts.append(tags) }
        if priority != .normal { parts.append(priority.rawValue) }
        if schedule.enabled { parts.append("Scheduled") }
        if !completion.folder.isEmpty { parts.append("Move on completion") }
        if completion.notify { parts.append("Notify") }
        if completion.reveal { parts.append("Show in Finder") }
        return parts.joined(separator: " · ")
    }
}

package struct Automation: Codable, Equatable, Sendable {
    package var paused = false
    package var rules = [DownloadRule]()
    package var folders: [DownloadRule] { rules.filter(\.smart) }
    package var actions: [DownloadRule] { rules.filter { !$0.smart } }
    package init() {}

    package func matching(_ input: RuleInput) -> [DownloadRule] {
        guard !paused else { return [] }
        return rules.filter { !$0.smart && $0.enabled && $0.valid && $0.matches(input) }
    }

    // Evaluate every rule against the same input. Later scalar actions take precedence.
    package func applying(to original: Addition, paths: [String: String], defaultFolder: String) -> Addition {
        var draft = original
        let matches = matching(RuleInput(original))
        draft.appliedRules = matches.map(\.name)
        for rule in matches {
            if !rule.category.isEmpty {
                draft.chooseCategory(rule.category, paths: paths, defaultFolder: defaultFolder)
            }
            if !rule.destination.isEmpty { draft.destination = rule.destination }
            if !rule.tags.isEmpty {
                var seen = Set<String>()
                draft.tags = [draft.tags, rule.tags].joined(separator: ",").split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
                    .joined(separator: ", ")
            }
            if rule.priority != .normal { draft.priority = rule.priority }
            if rule.schedule.enabled { draft.schedule = rule.schedule }
            if !rule.completion.folder.isEmpty { draft.completion.folder = rule.completion.folder }
            if rule.completion.reveal { draft.completion.reveal = true }
            if rule.completion.notify { draft.completion.notify = true }
        }
        return draft
    }
}
