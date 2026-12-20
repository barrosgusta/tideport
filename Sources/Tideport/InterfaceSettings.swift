// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import TransferCore

struct InterfaceSettings: View {
    let library: Library
    @Binding var selection: String?
    @State private var devices = [NetworkDevice]()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section {
            Picker("Network interface", selection: $selection) {
                Text("Any interface").tag(String?.none)
                ForEach(devices) { device in
                    Text(device.label).tag(Optional(device.name))
                }
                if let selection, !devices.contains(where: { $0.name == selection }) {
                    Text("\(selection) · Unavailable").tag(Optional(selection))
                }
            }
            if selection == library.preferences?.networkInterface {
                if library.network.blocked {
                    NetworkNotice(library: library)
                } else if case .bound(let name) = library.network {
                    Label("Using \(name)", systemImage: "network")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        } footer: {
            if selection != nil {
                Text(
                    "If the interface changes, transfers pause until you confirm. RSS, URL downloads, port forwarding and local discovery are off. Verify your VPN before resuming."
                )
            } else {
                Text(
                    "Choose an interface to pause transfers if it disconnects. A tunnel name alone cannot verify a VPN connection."
                )
            }
        }
        .task(id: phase) {
            #if !DOCUMENTATION_APP
                guard phase == .active else { return }
                while !Task.isCancelled {
                    let current = NetworkDevice.available().filter { $0.name != "lo0" }
                    if devices != current { devices = current }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            #endif
        }
    }
}

struct NetworkNotice: View {
    let library: Library

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "network.slash").foregroundStyle(.orange).accessibilityHidden(true)
            switch library.network {
            case .unavailable(let name):
                message("Transfers paused", "\(name) is unavailable. Reconnect or choose another interface.")
                Spacer(minLength: 0)
            case .confirm(let name):
                message("Confirm \(name)", "Check your connection before resuming.")
                Spacer(minLength: 0)
                Button("Resume") {
                    library.perform { try await $0.confirmInterface(name) }
                }
                .accessibilityLabel("Resume transfers on \(name)")
            default: EmptyView()
            }
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout.weight(.medium))
            Text(detail).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}
