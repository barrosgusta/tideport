// SPDX-License-Identifier: GPL-2.0-or-later
import CoreImage.CIFilterBuiltins
import SwiftUI

struct RemoteSettings: View {
    let library: Library

    var body: some View {
        @Bindable var remote = library.remote
        Form {
            Section {
                Toggle(
                    "Enable remote access",
                    isOn: Binding(
                        get: { remote.origin != nil },
                        set: { enabled in
                            if enabled { remote.start(library) } else { remote.stop() }
                        }))
                if let origin = remote.origin {
                    if remote.ready {
                        LabeledContent {
                            Link(origin.url.absoluteString, destination: origin.url).lineLimit(1)
                        } label: {
                            Label("Open viewer", systemImage: "safari")
                        }
                    } else {
                        ProgressView("Starting viewer…").controlSize(.small)
                    }
                    Toggle("Show transfer names to all browsers", isOn: $remote.showNames)
                } else {
                    TextField("Private HTTPS address", text: $remote.address, prompt: Text("Optional"))
                        .autocorrectionDisabled()
                    if let failure = remote.failure {
                        Text(failure).foregroundStyle(.red).font(.callout)
                    }
                }
            } header: {
                Text("Browser access")
            } footer: {
                if remote.origin == nil {
                    Text(
                        "Leave blank for this Mac or an SSH tunnel. For a phone, first set up a private HTTPS proxy to 127.0.0.1:8789. Never expose it publicly."
                    )
                    if let guide = URL(
                        string: "https://github.com/barrosgusta/tideport/blob/main/docs/remote-viewer.md")
                    {
                        Link("Connection guide", destination: guide)
                    }
                } else {
                    Text(
                        "Changes take effect immediately. Turning off the viewer or quitting Tideport ends every session."
                    )
                }
            }
            if remote.ready {
                pairing(remote)
                Section {
                    if remote.access.viewers.isEmpty {
                        Label("No paired browsers", systemImage: "laptopcomputer.and.iphone")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(remote.access.viewers) { browser in
                        HStack {
                            Image(systemName: "globe").foregroundStyle(.secondary)
                            VStack(alignment: .leading) {
                                Text(browser.label)
                                TimelineView(.periodic(from: .now, by: 10)) { _ in
                                    let seconds = max(
                                        0, browser.lastSeen.duration(to: .now).components.seconds)
                                    Text(
                                        seconds < 15
                                            ? "Connected" : "Last seen \(seconds)s ago"
                                    )
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Picker(
                                "Access for \(browser.label)",
                                selection: Binding(
                                    get: { browser.role },
                                    set: { remote.access.setRole($0, for: browser.id, at: .now) }
                                )
                            ) {
                                ForEach(RemoteAccess.Role.allCases, id: \.self) { role in
                                    Text(role.rawValue).tag(role)
                                }
                            }.labelsHidden().frame(width: 122)
                            Button("Revoke", role: .destructive) { remote.access.revoke(browser.id) }
                                .accessibilityLabel("Revoke \(browser.label)")
                        }
                    }
                    if !remote.access.viewers.isEmpty {
                        Button("Revoke All", role: .destructive) { remote.access.revokeAll() }
                    }
                } header: {
                    Text("Browsers")
                } footer: {
                    Text("Up to eight tabs. Pair again after a reload, 15 minutes of inactivity or 12 hours.")
                }
            }
            if !remote.history.isEmpty {
                Section("Remote activity") {
                    DisclosureGroup("Recent actions on this Mac") {
                        ForEach(remote.history) { event in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(event.browser).fontWeight(.medium)
                                    Text(event.action)
                                    Spacer()
                                    Text(event.date, style: .time).foregroundStyle(.secondary)
                                }
                                Text(event.result).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Button("Clear History") { remote.clearHistory() }
                    }
                }
            }
        }
        .task(id: remote.ready) {
            while remote.ready && !Task.isCancelled {
                remote.access.expire(at: .now)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder
    private func pairing(_ remote: RemoteViewer) -> some View {
        Section("Pair a browser") {
            if let browser = remote.access.pending {
                BrowserApproval(browser: browser, remote: remote).id(browser.id)
            } else if let invitation = remote.access.invitation, let origin = remote.origin {
                HStack(spacing: 16) {
                    let external = origin.url.scheme == "https"
                    if external, let image = qr(origin.url.absoluteString + "/#" + invitation.code) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable()
                            .frame(width: 108, height: 108).padding(12).background(
                                .white, in: .rect(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(
                            external
                                ? "Scan or enter this code in the viewer."
                                : "Open the viewer and enter this code.")
                        Text(invitation.code).font(.title.monospacedDigit()).tracking(2).textSelection(
                            .enabled)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let seconds = max(
                                0, ContinuousClock.now.duration(to: invitation.expires).components.seconds)
                            Text("Expires in \(seconds)s · Confirm here on the Mac")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Cancel") { remote.access.cancel() }
                }
            } else {
                Button("Pair Browser…", systemImage: "plus") { remote.access.invite(at: .now) }
                    .disabled(!remote.access.canInvite)
            }
        }
    }

    private func qr(_ address: String) -> CGImage? {
        let code = CIFilter.qrCodeGenerator()
        code.message = Data(address.utf8)
        guard let result = code.outputImage else { return nil }
        return CIContext().createCGImage(result, from: result.extent)
    }
}

private struct BrowserApproval: View {
    let browser: RemoteAccess.Browser
    let remote: RemoteViewer
    @State private var role = RemoteAccess.Role.viewer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Approve \(browser.label) only if the numbers match on both screens.")
            Picker("Access", selection: $role) {
                ForEach(RemoteAccess.Role.allCases, id: \.self) { role in
                    Text(role.rawValue).tag(role)
                }
            }.pickerStyle(.segmented)
            Text(
                role == .viewer
                    ? "Viewers can check progress and speeds."
                    : "Controllers can pause transfers, resume remote pauses and switch speed limits."
            )
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(browser.match).font(.title.monospacedDigit()).tracking(3)
                Spacer()
                Button("Deny", role: .destructive) { remote.access.revoke(browser.id) }
                Button("Approve") { remote.access.approve(browser.id, role: role, at: .now) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
