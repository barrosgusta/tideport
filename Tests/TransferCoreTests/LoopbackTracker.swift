// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Network
import TransferCore

// A tracker bound only to loopback. Return one compact peer address for the test seeder.
final class LoopbackTracker {
    private let listener: NWListener

    convenience init(seederPort: Int) throws {
        let body =
            Data("d8:intervali60e5:peers6:".utf8)
            + Data([127, 0, 0, 1, UInt8(seederPort >> 8), UInt8(seederPort & 255), 101])
        try self.init(body: body)
    }

    init(body: Data, responseDelay: TimeInterval = 0) throws {
        let config = NWParameters.tcp
        config.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: config)
        let response =
            Data(
                "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                    .utf8) + body
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { _, _, _, _ in
                DispatchQueue.global().asyncAfter(deadline: .now() + responseDelay) {
                    connection.send(
                        content: response, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        listener.start(queue: .global())
    }

    func announce() async throws -> String {
        for _ in 0..<100 {
            if let port = listener.port, port.rawValue != 0 {
                return "http%3A%2F%2F127.0.0.1%3A\(port.rawValue)%2Fannounce"
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw EngineFailure.rejected("No loopback listener.")
    }

    func stop() { listener.cancel() }
}
