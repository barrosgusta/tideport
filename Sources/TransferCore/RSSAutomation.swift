// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation
import TorrentBridge

struct RSSHistory: Codable {
    var baselines = [String: Date]()
    var seen = Set<String>()
    var imported = Set<String>()

    static func fingerprint(_ text: String) -> String {
        Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }

    // Observe items per feed so a nonmatching feed cannot consume a match in another.
    // The imported set deduplicates successful transfers by info hash across all feeds.
    mutating func observe(_ article: Feed.Article, in feed: String) -> Bool {
        var keys = Set<String>()
        if let id = article.id, !id.isEmpty { keys.insert(Self.fingerprint(feed + "\n" + id)) }
        if let link = article.torrentURL {
            if link.lowercased().hasPrefix("magnet:") {
                for item in URLComponents(string: link)?.queryItems ?? [] where item.name.lowercased() == "xt"
                {
                    if let value = item.value {
                        keys.insert(Self.fingerprint(feed + "\n" + value.lowercased()))
                    }
                }
            } else {
                keys.insert(Self.fingerprint(feed + "\n" + link))
            }
        }
        let fresh = !keys.isEmpty && seen.isDisjoint(with: keys)
        seen.formUnion(keys)
        return fresh
    }
}

extension Engine {
    func invalidateFeeds() {
        feedGeneration = UUID()
        lastFetched.removeAll()
    }

    func currentFeed(_ url: String, ticket: UUID) -> Bool {
        !Task.isCancelled && ticket == feedGeneration && directory != nil
            && preferences.rssProcessingEnabled && profile.subscriptions[url] != nil
    }

    func processFeed(_ feed: Feed, ticket: UUID) async throws {
        let url = feed.url
        guard currentFeed(url, ticket: ticket), !automation.paused, !feed.hasError else { return }
        var history = profile.rss ?? RSSHistory()
        let baseline = history.baselines[url] == nil
        let cutoff = history.baselines[url] ?? Date.now
        history.baselines[url] = cutoff
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        let fresh = feed.articles.filter { article in
            guard history.observe(article, in: url), article.isRead != true else { return false }
            if let date = article.date,
                let published = formatter.date(from: date) ?? (try? Date(date, strategy: .iso8601))
            {
                return published > cutoff
            }
            return true
        }
        guard baseline || history.seen.count != profile.rss?.seen.count else { return }
        profile.rss = history
        // Commit observations before any network or transfer work. Never replay the backlog.
        if baseline {
            recordEvent(
                URL(string: url)?.host ?? "RSS", "Initial scan · \(feed.articles.count) existing articles",
                .skipped)
        }
        try persist()
        guard !baseline else { return }
        let rules = automation.actions.filter {
            $0.enabled && $0.autoDownload && $0.source == .rss && ($0.location.isEmpty || $0.location == url)
        }
        guard !rules.isEmpty else { return }
        var attempts = 0
        for article in fresh {
            guard currentFeed(url, ticket: ticket) else { return }
            let title = article.title ?? "Untitled article"
            guard let link = article.torrentURL, Addition.accepts(link),
                article.enclosure == true || link.lowercased().hasPrefix("magnet:")
                    || URL(string: link)?.pathExtension.lowercased() == "torrent"
            else {
                recordEvent(title, "No torrent enclosure or magnet", .skipped)
                continue
            }
            var draft = Addition(preferences: preferences)
            draft.source = link
            draft.origin = .rss
            draft.originLocation = url
            draft.articleTitle = article.title
            draft.rssTicket = ticket
            let input = RuleInput(draft)
            let candidates = rules.filter { rule in
                // Avoid fetching metadata when a required title condition already fails.
                if rule.conditions.contains(where: {
                    $0.field == .name && (rule.matchAll || $0.exclude) && !$0.matches(input, now: .now)
                }) {
                    return false
                }
                return rule.matches(input) || rule.conditions.contains { $0.field != .name }
            }
            guard !candidates.isEmpty else {
                recordEvent(title, "No matching RSS rule", .skipped)
                continue
            }
            guard attempts < 25 else {
                recordEvent(
                    URL(string: url)?.host ?? "RSS",
                    "Review remaining articles manually · 25 candidates per refresh", .skipped)
                break
            }
            attempts += 1
            do {
                let magnet = link.lowercased().hasPrefix("magnet:")
                if magnet {
                    let id = try TPSource.magnetLink(link).identifier
                    guard profile.transfers[id] == nil, profile.rss?.imported.contains(id) != true else {
                        recordEvent(title, "Already imported", .skipped)
                        continue
                    }
                }
                if !magnet || draft.start
                    || candidates.contains(where: { $0.conditions.contains { $0.field != .name } })
                {
                    draft.metadata = try await preview(source: link, timeout: .seconds(15))
                }
                defer { if let metadata = draft.metadata { cancelPreview(metadata) } }
                guard currentFeed(url, ticket: ticket) else { return }
                let key = try draft.metadata?.hash ?? TPSource.magnetLink(link).identifier
                guard profile.transfers[key] == nil, profile.rss?.imported.contains(key) != true else {
                    recordEvent(title, "Already imported", .skipped)
                    continue
                }
                guard automation.matching(RuleInput(draft)).contains(where: \.autoDownload) else {
                    recordEvent(title, "No matching RSS rule", .skipped)
                    continue
                }
                let result = automation.applying(
                    to: draft, paths: profile.categories, defaultFolder: preferences.savePath)
                try await add(result)
                if let id = article.id { profile.subscriptions[url]?.insert(id) }
            } catch is CancellationError { return } catch {
                guard currentFeed(url, ticket: ticket) else { return }
                recordEvent(title, error.localizedDescription, .failed)
            }
        }
        try persist()
    }
}
