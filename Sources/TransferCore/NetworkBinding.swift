// SPDX-License-Identifier: GPL-2.0-or-later
import Darwin
import Foundation
import TorrentBridge

/// Only the BSD name is saved. The index and addresses identify an interface for
/// the lifetime of an approval and are never logged or written to the profile.
package struct NetworkDevice: Equatable, Identifiable, Sendable {
    package let name: String
    let index: UInt32
    let tunnel: Bool
    private var addresses = Set<Data>()
    package var id: String { name }
    package var label: String { tunnel ? "\(name) · Tunnel" : name }

    init(name: String, index: UInt32, tunnel: Bool) {
        self.name = name
        self.index = index
        self.tunnel = tunnel
    }

    package static func available() -> [NetworkDevice] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return [] }
        defer { freeifaddrs(head) }
        var devices = [String: NetworkDevice]()
        for entry in sequence(first: head, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            let required = UInt32(IFF_UP | IFF_RUNNING)
            guard item.ifa_flags & required == required, let address = item.ifa_addr else { continue }
            let bytes: Data
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                var ip = UnsafeRawPointer(address).load(as: sockaddr_in.self).sin_addr
                let value = UInt32(bigEndian: ip.s_addr)
                guard value != 0, value >> 16 != 0xa9fe else { continue }
                bytes = withUnsafeBytes(of: &ip) { Data($0) }
            case AF_INET6:
                var ip = UnsafeRawPointer(address).load(as: sockaddr_in6.self).sin6_addr
                bytes = withUnsafeBytes(of: &ip) { Data($0) }
                guard bytes.contains(where: { $0 != 0 }), !(bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80)
                else { continue }
            default: continue
            }
            let name = String(cString: item.ifa_name)
            // Keep libtorrent's comma-separated device and port syntax out of BSD names.
            guard !name.contains(where: { $0 == "," || $0 == ":" || $0.isWhitespace }) else { continue }
            let index = if_nametoindex(item.ifa_name)
            guard index != 0 else { continue }
            let tunnel = item.ifa_flags & UInt32(IFF_POINTOPOINT) != 0 || name.hasPrefix("utun")
            devices[name, default: Self(name: name, index: index, tunnel: tunnel)].addresses.insert(bytes)
        }
        return devices.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

package enum NetworkStatus: Equatable, Sendable {
    case automatic
    case bound(String)
    case unavailable(String)
    case confirm(String)

    package var blocked: Bool {
        switch self {
        case .unavailable, .confirm: true
        case .automatic, .bound: false
        }
    }
}

struct NetworkBinding: Equatable {
    private(set) var status = NetworkStatus.automatic
    private var current: NetworkDevice?

    mutating func check(
        _ name: String?, devices: [NetworkDevice], startup: Bool = false, confirm: Bool = false
    ) {
        guard let name else {
            self = NetworkBinding()
            return
        }
        guard let device = devices.first(where: { $0.name == name }) else {
            current = nil
            status = .unavailable(name)
            return
        }
        // Tunnel numbers can be reused by other services, even under the same name.
        let unchanged = current == device && status == .bound(name)
        current = device
        status = confirm || unchanged || (startup && !device.tunnel) ? .bound(name) : .confirm(name)
    }
}

extension Engine {
    func checkNetwork() throws {
        guard let name = preferences.networkInterface else { return }
        var next = binding
        next.check(name, devices: devices())
        if next != binding { try applyNetwork(next) }
    }

    package func confirmInterface(_ name: String) throws {
        guard name == preferences.networkInterface, case .confirm(name) = binding.status else {
            throw EngineFailure.rejected("Check the selected interface in Connection settings.")
        }
        var next = binding
        let inventory = devices()
        next.check(name, devices: inventory)
        if next == binding {
            next.check(name, devices: inventory, confirm: true)
        }
        try applyNetwork(next)
        if next.status.blocked {
            throw EngineFailure.rejected(
                "The interface changed again. Check your connection before resuming.")
        }
    }

    private func applyNetwork(_ next: NetworkBinding) throws {
        try session.configure(
            preferences.options(alternate: profile.alternate), interface: preferences.networkInterface,
            blocked: next.status.blocked)
        binding = next
        state.reset = true
        switch binding.status {
        case .unavailable: log("Selected network interface unavailable. Transfers paused.", warning: true)
        case .confirm: log("Confirm the network interface to resume transfers.")
        case .bound: log("Resumed on the selected network interface.")
        case .automatic: break
        }
    }
}
