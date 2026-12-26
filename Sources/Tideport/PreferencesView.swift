import SwiftUI
// SPDX-License-Identifier: GPL-2.0-or-later
import TransferCore

struct PreferencesView: View {
    let library: Library
    var body: some View {
        if library.ready, let settings = library.preferences {
            SettingsForm(library: library, draft: settings)
        } else {
            ContentUnavailableView("Start the engine to edit settings", systemImage: "gearshape")
                .frame(width: 460, height: 230)
        }
    }
}

struct SettingsForm: View {
    let library: Library
    @State var draft: Preferences
    @State var tab = 0
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $tab) {
                Tab("Downloads", systemImage: "arrow.down.circle", value: 0) {
                    Form {
                        Section("Default folder") { FolderField(path: $draft.savePath) }
                        Toggle("Start new torrents stopped", isOn: $draft.addStoppedEnabled)
                        Toggle("Add to top of queue", isOn: $draft.addToTopOfQueue)
                        Toggle("Preallocate disk space", isOn: $draft.preallocateAll)
                        Section("RSS") {
                            Toggle("Enable RSS processing", isOn: $draft.rssProcessingEnabled)
                            if draft.rssProcessingEnabled {
                                Stepper(
                                    "Refresh every \(draft.rssMinutes) minutes", value: $draft.rssMinutes,
                                    in: 5...1440, step: 5)
                                Text(
                                    draft.networkInterface == nil
                                        ? "Feeds refresh while Tideport runs. Enable automatic downloads in Automation."
                                        : "Feed refreshes are paused while a network interface is selected."
                                )
                                .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Tab("macOS", systemImage: "macbook", value: 1) {
                    IntegrationSettings(options: $draft.options)
                }
                Tab("Storage", systemImage: "externaldrive", value: 2) {
                    StorageSettings(library: library, draft: $draft)
                }
                Tab("Connection", systemImage: "network", value: 3) {
                    Form {
                        InterfaceSettings(library: library, selection: $draft.networkInterface)
                        number("Listening port", $draft.listenPort)
                        Toggle("Use UPnP or NAT-PMP port forwarding", isOn: restricted($draft.upnp))
                            .disabled(draft.networkInterface != nil)
                        number("Maximum connections", $draft.maxConnec)
                        number("Connections per torrent", $draft.maxConnecPerTorrent)
                        Section("Peer discovery") {
                            Toggle("Distributed hash table (DHT)", isOn: $draft.dht)
                            Toggle("Peer exchange (PeX)", isOn: $draft.pex)
                            Toggle("Local peer discovery", isOn: restricted($draft.lsd))
                                .disabled(draft.networkInterface != nil)
                        }
                    }
                }
                Tab("Speed", systemImage: "speedometer", value: 4) {
                    Form {
                        Section("Regular limits") {
                            speed("Download", $draft.dlLimit)
                            speed("Upload", $draft.upLimit)
                        }
                        Section("Alternative limits") {
                            speed("Download", $draft.altDlLimit)
                            speed("Upload", $draft.altUpLimit)
                        }
                        ScheduleSettings(schedule: $draft.options.schedule)
                        Text("Use 0 for unlimited speed. Switch limits with the tortoise in the status bar.")
                            .foregroundStyle(.secondary)
                    }
                }
                Tab("Queue", systemImage: "list.number", value: 5) {
                    Form {
                        Toggle("Enable torrent queue", isOn: $draft.queueingEnabled)
                        Section("Maximum active transfers") {
                            number("Downloads", $draft.maxActiveDownloads)
                            number("Uploads", $draft.maxActiveUploads)
                            number("Total", $draft.maxActiveTorrents)
                        }.disabled(!draft.queueingEnabled)
                    }
                }
                Tab("Remote", systemImage: "ipad.and.iphone", value: 6) {
                    RemoteSettings(library: library)
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                if let error {
                    Text(error).foregroundStyle(.red).font(.caption)
                } else {
                    Text("libtorrent \(library.version)").foregroundStyle(.secondary).font(.caption)
                }
                Spacer()
                Button("Revert") {
                    if let original = library.preferences { draft = original }
                    error = nil
                }
                Button("Apply") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            let proposed = draft
                            if proposed.savePath != library.preferences?.savePath,
                                let problem = await Destination.inspect(proposed.savePath).problem
                            {
                                throw EngineFailure.rejected(problem)
                            }
                            if proposed.tempPathEnabled
                                && (proposed.tempPath != library.preferences?.tempPath
                                    || library.preferences?.tempPathEnabled != true),
                                let problem = await Destination.inspect(proposed.tempPath).problem
                            {
                                throw EngineFailure.rejected(problem)
                            }
                            if proposed.options.notifications
                                && library.preferences?.options.notifications != true
                            {
                                try await IntegrationSettings.authorize()
                            }
                            try await library.update(proposed)
                            if let saved = library.preferences { draft = saved }
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }.keyboardShortcut(.defaultAction).disabled(!valid)
            }.padding().disabled(saving || library.preferences == draft)
        }.frame(width: 720, height: 570)
    }

    private func restricted(_ setting: Binding<Bool>) -> Binding<Bool> {
        draft.networkInterface == nil ? setting : .constant(false)
    }

    var valid: Bool {
        draft.options.schedule.valid && draft.savePath.hasPrefix("/")
            && (!draft.tempPathEnabled || draft.tempPath.hasPrefix("/"))
            && (1...65535).contains(draft.listenPort)
            && [
                draft.maxConnec, draft.maxConnecPerTorrent, draft.maxActiveDownloads, draft.maxActiveUploads,
                draft.maxActiveTorrents,
            ]
            .allSatisfy { $0 == -1 || (1...1_000_000).contains($0) }
    }

    func number(_ title: String, _ value: Binding<Int>) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .number.grouping(.never))
                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 95)
        }
    }

    func speed(_ title: String, _ value: Binding<Int>) -> some View {
        number(
            "\(title) (KiB/s)",
            Binding(
                get: { value.wrappedValue / 1024 },
                set: { value.wrappedValue = max(0, min($0, 2_097_151)) * 1024 }))
    }
}
