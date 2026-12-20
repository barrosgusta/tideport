// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

package enum FeedAction: Sendable { case subscribe, refresh, markRead, remove }

extension Engine {
    func cancelRequests() {
        for request in requests.values { request.invalidateAndCancel() }
        requests.removeAll()
    }

    func fetch(_ source: String, limit: Int) async throws -> Data {
        // URLSession does not inherit libtorrent's interface binding.
        guard preferences.networkInterface == nil else {
            throw EngineFailure.rejected(
                "URL downloads are off while an interface is selected. Open a local torrent file or magnet instead."
            )
        }
        guard let url = URL(string: source), ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            throw EngineFailure.rejected("Enter an HTTP or HTTPS URL.")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 60
        let loader = URLSession(configuration: configuration)
        let token = UUID()
        requests[token] = loader
        defer {
            requests[token] = nil
            loader.invalidateAndCancel()
        }
        let (stream, response) = try await loader.bytes(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            response.expectedContentLength <= limit
        else { throw EngineFailure.rejected("Couldn’t load this URL.") }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { throw EngineFailure.rejected("Download exceeds the size limit.") }
            data.append(byte)
        }
        guard requests[token] != nil else { throw CancellationError() }
        return data
    }

    package func feed(_ action: FeedAction, url: String) throws {
        switch action {
        case .subscribe:
            if profile.subscriptions[url] == nil {
                profile.subscriptions[url] = []
                profile.rss?.baselines.removeValue(forKey: url)
            }
        case .refresh: lastFetched[url] = nil
        case .markRead:
            profile.subscriptions[url]?.formUnion(feeds[url]?.articles.compactMap(\.id) ?? [])
            lastFetched[url] = nil
        case .remove:
            invalidateFeeds()
            profile.rss?.baselines.removeValue(forKey: url)
            profile.subscriptions[url] = nil
            feeds[url] = nil
            lastFetched[url] = nil
        }
        try persist()
    }

    package func feedCache() -> [String: Feed] {
        var result = feeds
        for url in profile.subscriptions.keys where result[url] == nil {
            result[url] = Feed(url: url, hasError: false, articles: [])
        }
        return result
    }

    package func feedSamples() -> [RuleInput] {
        feeds.values.flatMap { feed in
            feed.articles.map { article in
                var draft = Addition(preferences: preferences)
                draft.origin = .rss
                draft.originLocation = feed.url
                draft.articleTitle = article.title
                draft.source = article.torrentURL ?? ""
                return RuleInput(draft)
            }
        }
    }

    package func subscriptions() async -> [String: Feed] {
        guard polling == nil, directory != nil, preferences.networkInterface == nil else {
            return feedCache()
        }
        let request = UUID()
        polling = request
        defer { if polling == request { polling = nil } }
        let ticket = feedGeneration
        for url in profile.subscriptions.keys.sorted() {
            guard ticket == feedGeneration, !Task.isCancelled else { break }
            if feeds[url] == nil { feeds[url] = Feed(url: url, hasError: false, articles: []) }
            guard preferences.rssProcessingEnabled, !automation.paused,
                !(preferences.options.onBattery && policy.onBattery),
                Date.now.timeIntervalSince(lastFetched[url] ?? .distantPast)
                    >= Double(preferences.rssMinutes * 60)
            else { continue }
            lastFetched[url] = .now
            do {
                let data = try await fetch(url, limit: 8 * 1024 * 1024)
                guard currentFeed(url, ticket: ticket) else { break }
                let previous = profile.subscriptions[url] ?? []
                let feed = try FeedReader().parse(data, url: url, read: previous)
                feeds[url] = feed
                try await processFeed(feed, ticket: ticket)
                guard currentFeed(url, ticket: ticket) else { break }
                if let read = profile.subscriptions[url], read != previous {
                    feeds[url] = try FeedReader().parse(data, url: url, read: read)
                }
            } catch {
                if currentFeed(url, ticket: ticket) {
                    try? importEvent(
                        URL(string: url)?.host ?? "RSS", detail: error.localizedDescription, result: .failed)
                    feeds[url] = Feed(url: url, hasError: true, articles: feeds[url]?.articles ?? [])
                }
            }
        }
        return feeds
    }
}

final class FeedReader: NSObject, XMLParserDelegate {
    private var isFeed = false
    private var items = [Feed.Article]()
    private var fields = [String: String]()
    private var value = ""
    private var seen = Set<String>()

    func parse(_ data: Data, url: String, read: Set<String>) throws -> Feed {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        seen = read
        guard parser.parse(), isFeed else { throw EngineFailure.rejected("Invalid RSS feed.") }
        return Feed(url: url, hasError: false, articles: items)
    }
    func parser(
        _ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
        qualifiedName: String?, attributes attrs: [String: String]
    ) {
        value = ""
        if ["rss", "feed", "rdf:RDF"].contains(element) { isFeed = true }
        if element == "item" || element == "entry" { fields.removeAll() }
        if element == "enclosure" || attrs["rel"] == "enclosure" {
            fields["torrent"] = attrs["url"] ?? attrs["href"]
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { value += String(decoding: data, as: UTF8.self) }
    func parser(
        _ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?
    ) {
        fields[element] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard element == "item" || element == "entry" else { return }
        let link = fields["torrent"] ?? fields["magnetURI"] ?? fields["link"]
        let id = fields["guid"] ?? fields["id"] ?? link ?? fields["title"] ?? ""
        items.append(
            .init(
                title: fields["title"], id: id, torrentURL: link, link: fields["link"],
                date: fields["pubDate"] ?? fields["published"] ?? fields["updated"],
                isRead: seen.contains(id),
                enclosure: fields["torrent"] != nil))
    }
}
