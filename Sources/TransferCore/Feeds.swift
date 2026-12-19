// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

package enum FeedAction: Sendable { case subscribe, refresh, markRead, remove }

extension Engine {
    func fetch(_ source: String, limit: Int) async throws -> Data {
        guard let url = URL(string: source), ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            throw EngineFailure.rejected("Enter an HTTP or HTTPS URL.")
        }
        let (stream, response) = try await URLSession.shared.bytes(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            response.expectedContentLength <= limit
        else { throw EngineFailure.rejected("Couldn’t load this URL.") }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { throw EngineFailure.rejected("Download exceeds the size limit.") }
            data.append(byte)
        }
        return data
    }

    package func feed(_ action: FeedAction, url: String) throws {
        switch action {
        case .subscribe: profile.subscriptions[url] = profile.subscriptions[url] ?? []
        case .refresh: lastFetched[url] = nil
        case .markRead:
            profile.subscriptions[url]?.formUnion(feeds[url]?.articles.compactMap(\.id) ?? [])
            lastFetched[url] = nil
        case .remove:
            profile.subscriptions[url] = nil
            feeds[url] = nil
            lastFetched[url] = nil
        }
        try persist()
    }

    package func subscriptions() async -> [String: Feed] {
        for (url, read) in profile.subscriptions {
            if feeds[url] == nil { feeds[url] = Feed(url: url, hasError: false, articles: []) }
            guard preferences.rssProcessingEnabled,
                Date.now.timeIntervalSince(lastFetched[url] ?? .distantPast) > 900
            else { continue }
            lastFetched[url] = .now
            do {
                let data = try await fetch(url, limit: 8 * 1024 * 1024)
                guard profile.subscriptions[url] != nil else { continue }
                feeds[url] = try FeedReader().parse(data, url: url, read: read)
            } catch {
                if !Task.isCancelled, profile.subscriptions[url] != nil {
                    feeds[url] = Feed(url: url, hasError: true, articles: feeds[url]?.articles ?? [])
                }
            }
        }
        return feeds
    }
}

final class FeedReader: NSObject, XMLParserDelegate {
    private var items = [Feed.Article]()
    private var fields = [String: String]()
    private var value = ""
    private var seen = Set<String>()

    func parse(_ data: Data, url: String, read: Set<String>) throws -> Feed {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        seen = read
        guard parser.parse() else { throw EngineFailure.rejected("Invalid RSS feed.") }
        return Feed(url: url, hasError: false, articles: items)
    }
    func parser(
        _ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
        qualifiedName: String?, attributes attrs: [String: String]
    ) {
        value = ""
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
                date: fields["pubDate"] ?? fields["updated"], isRead: seen.contains(id)))
    }
}
