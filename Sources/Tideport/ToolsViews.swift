import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct LogView: View {
    let library: Library
    @State private var entries: [LogEntry] = []
    @State private var failure: String?

    var body: some View {
        List(
            entries.reversed().filter {
                library.query.isEmpty || $0.message.localizedCaseInsensitiveContains(library.query)
            }
        ) { entry in
            HStack(alignment: .top) {
                Text(Date(timeIntervalSince1970: Double(entry.timestamp)), style: .time)
                    .monospacedDigit().foregroundStyle(.secondary)
                Image(systemName: entry.type >= 4 ? "exclamationmark.triangle" : "info.circle")
                    .foregroundStyle(entry.type >= 4 ? Color.orange : Color.secondary)
                Text(entry.message).textSelection(.enabled)
            }.font(.callout).padding(.vertical, 3)
        }.overlay { if let failure { Text(failure) } }
            .task {
                while !Task.isCancelled {
                    do {
                        let more = await library.engine.logs(after: entries.last?.id ?? -1)
                        entries.append(contentsOf: more)
                        if entries.count > 1000 { entries.removeFirst(entries.count - 1000) }
                        try await Task.sleep(for: .seconds(2))
                    } catch {
                        if !Task.isCancelled { failure = error.localizedDescription }
                        return
                    }
                }
            }
    }
}

struct FeedsView: View {
    let library: Library
    @State private var feeds: [String: Feed] = [:]
    @State private var failure: String?
    @State private var removing: String?

    var body: some View {
        VStack {
            HStack {
                Button("Add Feed…", systemImage: "plus") { library.editor = .feed }
                Spacer()
                if library.preferences?.networkInterface != nil {
                    Text("RSS is paused while an interface is selected.").foregroundStyle(.secondary)
                } else if library.preferences?.rssProcessingEnabled == false {
                    Text("RSS processing is off.").foregroundStyle(.secondary)
                    SettingsLink { Text("Settings…") }
                }
            }.padding(.horizontal).padding(.top, 10)
            List {
                ForEach(feeds.keys.sorted(), id: \.self) { path in
                    if let feed = feeds[path] {
                        Section {
                            ForEach(Array(feed.articles.enumerated()), id: \.offset) { _, article in
                                if library.query.isEmpty
                                    || (article.title ?? "").localizedCaseInsensitiveContains(library.query)
                                {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(article.title ?? "Untitled").fontWeight(
                                                article.isRead == true ? .regular : .semibold)
                                            Text(article.date ?? "").font(.caption).foregroundStyle(
                                                .secondary)
                                        }
                                        Spacer()
                                        if let link = article.torrentURL, Addition.accepts(link),
                                            let url = URL(string: link)
                                        {
                                            Button("Add Torrent…", systemImage: "plus.circle") {
                                                library.receive(url, feed: path, title: article.title)
                                            }
                                        }
                                    }
                                }
                            }
                        } header: {
                            HStack {
                                if feed.hasError { Image(systemName: "exclamationmark.triangle") }
                                Text(path).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Menu("Feed Options", systemImage: "ellipsis.circle") {
                                    Button("New Download Rule…") {
                                        var rule = DownloadRule()
                                        rule.source = .rss
                                        rule.location = path
                                        library.editor = .rule(rule)
                                    }
                                    Button("Refresh") {
                                        library.perform {
                                            try await $0.feed(.refresh, url: path)
                                            _ = await $0.subscriptions()
                                        }
                                    }
                                    Button("Mark All as Read") {
                                        library.perform {
                                            try await $0.feed(.markRead, url: path)
                                            _ = await $0.subscriptions()
                                        }
                                    }
                                    Button("Remove…", role: .destructive) { removing = path }
                                }.fixedSize()
                            }
                        }
                    }
                }
            }.overlay {
                if let failure {
                    Text(failure)
                } else if feeds.isEmpty {
                    ContentUnavailableView("No Feeds", systemImage: "dot.radiowaves.left.and.right")
                }
            }
        }.confirmationDialog(
            "Remove this feed?",
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { path in
            Button("Remove Feed", role: .destructive) {
                library.perform { try await $0.feed(.remove, url: path) }
            }
        } message: {
            Text($0)
        }
        .task {
            while !Task.isCancelled {
                feeds = await library.engine.feedCache()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }
}
