import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct InspectorView: View {
    let library: Library
    var body: some View {
        if library.selected.count == 1, let item = library.selected.first {
            TorrentInspector(library: library, item: item).id(item.id)
        } else {
            ContentUnavailableView(
                "Select One Transfer", systemImage: "sidebar.right",
                description: Text("Inspect files, trackers and peers."))
        }
    }
}

private struct TorrentInspector: View {
    let library: Library
    let item: Torrent
    @AppStorage("detailTab") private var tab = "Info"
    @State private var pieces = [Int]()
    @State private var availability = [Int]()
    @State private var files: [TorrentFile] = []
    @State private var trackers: [Tracker] = []
    @State private var peers: [String: Peer] = [:]
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(item.name, systemImage: item.symbol).font(.headline).lineLimit(3)
                .textSelection(.enabled).padding(.horizontal)
            Picker("View", selection: $tab) {
                ForEach(["Info", "Files", "Trackers", "Peers"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal)
            if let failure {
                Text(failure).foregroundStyle(.secondary).padding()
            } else {
                switch tab {
                case "Files": fileList
                case "Trackers": trackerList
                case "Peers": peerList
                default: overview
                }
            }
        }.padding(.top).task(id: tab) {
            failure = nil
            while !Task.isCancelled {
                if !NSApp.isActive {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    continue
                }
                do {
                    switch tab {
                    case "Files": files = try await library.engine.files(item.id)
                    case "Trackers": trackers = try await library.engine.trackers(item.id)
                    case "Peers": peers = try await library.engine.peers(item.id)
                    default: (pieces, availability) = try await library.engine.pieces(item.id)
                    }
                    failure = nil
                } catch { if !Task.isCancelled { failure = error.localizedDescription } }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    var overview: some View {
        Form {
            Section("Transfer") {
                LabeledContent("Status", value: item.status)
                if !item.error.isEmpty { Text(item.error).foregroundStyle(.red) }
                LabeledContent("Size", value: bytes(item.size))
                LabeledContent(
                    "Progress", value: item.progress.formatted(.percent.precision(.fractionLength(1))))
                LabeledContent("Downloaded", value: bytes(item.downloaded))
                LabeledContent("Uploaded", value: bytes(item.uploaded))
                LabeledContent("Seeds", value: String(item.numSeeds))
                LabeledContent("Peers", value: String(item.numLeechs))
                if item.priority > 0 { LabeledContent("Queue position", value: String(item.priority)) }
            }
            if !pieces.isEmpty {
                Section("Pieces") {
                    PieceMap(states: pieces, availability: availability)
                }
            }
            Section("Details") {
                LabeledContent("Category", value: item.category.isEmpty ? "None" : item.category)
                LabeledContent("Tags", value: item.tags.isEmpty ? "None" : item.tags)
                Text(item.hash).font(.caption.monospaced()).textSelection(.enabled)
            }
            Section("Save location") {
                Text(item.savePath).textSelection(.enabled)
                FinderActions(library: library, item: item)
            }
        }.formStyle(.grouped)
    }

    var fileList: some View {
        List(files) { file in
            VStack(alignment: .leading) {
                Text(file.name).lineLimit(2).truncationMode(.middle).help(file.name)
                HStack {
                    Text(bytes(file.size)).foregroundStyle(.secondary)
                    Spacer()
                    Picker(
                        "Priority",
                        selection: Binding(
                            get: { file.priority },
                            set: { priority in
                                library.act(.priority(file.index, priority), on: [item])
                            })
                    ) {
                        Text("Skip").tag(0)
                        Text("Normal").tag(1)
                        Text("High").tag(6)
                        Text("Maximum").tag(7)
                    }.labelsHidden().fixedSize()
                }.font(.caption)
                ProgressView(value: max(0, min(1, file.progress)))
            }.padding(.vertical, 4)
                .contextMenu { FinderActions(library: library, item: item, file: file) }
        }.overlay { if files.isEmpty { Text("Waiting for metadata").foregroundStyle(.secondary) } }
    }

    var trackerList: some View {
        List {
            Button("Add Tracker…", systemImage: "plus") { library.editor = .tracker(item) }
            ForEach(trackers) { tracker in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tracker.url).lineLimit(2).textSelection(.enabled)
                    Text(
                        "\(tracker.label) · \(max(0,tracker.numPeers)) peers · \(max(0,tracker.numSeeds)) seeds"
                    )
                    .foregroundStyle(.secondary).font(.caption)
                    if !tracker.msg.isEmpty { Text(tracker.msg).font(.caption) }
                }.padding(.vertical, 4)
            }
        }
    }

    var peerList: some View {
        VStack {
            Button("Add Peer…", systemImage: "plus") { library.editor = .peer(item) }
            List(peers.keys.sorted(), id: \.self) { key in
                if let peer = peers[key] {
                    VStack(alignment: .leading) {
                        Text(key).textSelection(.enabled)
                        Text(peer.client).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Label(rate(peer.dlSpeed), systemImage: "arrow.down")
                            Label(rate(peer.upSpeed), systemImage: "arrow.up")
                            Spacer()
                            Text(peer.progress, format: .percent)
                        }.font(.caption).monospacedDigit()
                    }
                }
            }.overlay { if peers.isEmpty { Text("No connected peers").foregroundStyle(.secondary) } }
        }
    }
}
