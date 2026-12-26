// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Network

/// An optional dedicated HTTPS origin is terminated by a private, Host-preserving proxy on this Mac.
struct ViewerOrigin: Equatable {
    static let port: UInt16 = 8789
    static let local = "http://127.0.0.1:\(port)"
    let url: URL
    let authority: String

    init?(_ address: String) {
        let value = address.isEmpty ? Self.local : address.lowercased()
        let trimmed = value.hasSuffix("/") ? String(value.dropLast()) : value
        guard let url = URL(string: trimmed), let host = url.host(), !host.isEmpty,
            host.utf8.count <= 253,
            host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                (1...63).contains($0.count) && !$0.hasPrefix("-") && !$0.hasSuffix("-")
                    && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            })
        else { return nil }
        let authority = host + (url.port.map { ":\($0)" } ?? "")
        guard trimmed == Self.local || trimmed == "https://" + authority,
            (1...65535).contains(url.port ?? 443)
        else { return nil }
        if url.port == 443, let canonical = URL(string: "https://" + host) {
            self.url = canonical
            self.authority = host
        } else {
            self.url = url
            self.authority = authority
        }
    }
}

/// One bounded, bodyless request per connection. No URL parameters, pipelining, upgrades or CORS.
struct ViewerRequest {
    let route: String
    let headers: [String: String]
    static let limit = 8192
    static let end = Data("\r\n\r\n".utf8)

    init?(_ data: Data, origin: ViewerOrigin) {
        guard data.count <= Self.limit, data.suffix(4) == Self.end,
            let raw = String(data: data.dropLast(4), encoding: .ascii)
        else { return nil }
        let lines = raw.components(separatedBy: "\r\n")
        guard let line = lines.first, line.hasSuffix(" HTTP/1.1") else { return nil }
        route = String(line.dropLast(9))
        var fields = [String: String]()
        for field in lines.dropFirst() {
            guard let colon = field.firstIndex(of: ":"),
                field.utf8.allSatisfy({ (32...126).contains($0) })
            else { return nil }
            let name = field[..<colon].lowercased()
            guard !name.isEmpty, fields[name] == nil,
                name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
            else { return nil }
            fields[name] = field[field.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard fields["host"]?.lowercased() == origin.authority,
            fields["transfer-encoding"] == nil, fields["upgrade"] == nil,
            (fields["content-length"] ?? "0") == "0"
        else { return nil }
        if route.hasPrefix("POST ") {
            guard fields["origin"] == origin.url.absoluteString,
                (fields["sec-fetch-site"] ?? "same-origin") == "same-origin"
            else { return nil }
        }
        headers = fields
    }
}

struct ViewerResponse {
    let bytes: Data
    init(_ status: String, _ content: Data = Data(), type: String = "application/json") {
        let policy =
            "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; "
            + "base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
        let lines = [
            "HTTP/1.1 " + status, "Content-Type: " + type, "Content-Length: \(content.count)",
            "Connection: close", "Cache-Control: no-store", "Content-Security-Policy: " + policy,
            "X-Content-Type-Options: nosniff", "Referrer-Policy: no-referrer", "X-Frame-Options: DENY", "",
            "",
        ]
        bytes = Data(lines.joined(separator: "\r\n").utf8) + content
    }

    static func json(_ value: some Encodable) -> Self {
        guard let body = try? JSONEncoder().encode(value) else { return Self("500 Internal Server Error") }
        return Self("200 OK", body)
    }

    static let pages: [String: Self] = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        var pages = [String: Self]()
        for (route, file, type) in [
            ("GET /", "index.html", "text/html"), ("GET /viewer.css", "viewer.css", "text/css"),
            ("GET /viewer.js", "viewer.js", "text/javascript"),
        ] {
            if let url = bundle.url(forResource: file, withExtension: nil, subdirectory: "RemoteWeb"),
                let data = try? Data(contentsOf: url)
            {
                pages[route] = Self("200 OK", data, type: type + "; charset=utf-8")
            }
        }
        return pages
    }()
}

enum ViewerTransport {
    static func listener(port: UInt16) throws -> NetworkListener<TCP> {
        try NetworkListener(
            using: .parameters { TCP() }
                .localEndpoint(
                    .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
                )
                .requiredInterfaceType(.loopback))
    }

    @concurrent
    static func serve(
        _ connection: NetworkConnection<TCP>, origin: ViewerOrigin,
        reply: @escaping @MainActor @Sendable (ViewerRequest) async -> ViewerResponse
    ) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await Task.sleep(for: .seconds(5)) }
            group.addTask {
                do {
                    var data = Data()
                    while data.count < ViewerRequest.limit {
                        let chunk = try await connection.receive(atMost: ViewerRequest.limit - data.count)
                        guard !chunk.content.isEmpty else { return }
                        data.append(chunk.content)
                        if data.range(
                            of: ViewerRequest.end, options: [],
                            in: max(0, data.count - chunk.content.count - 3)..<data.count) != nil
                        {
                            break
                        }
                    }
                    try Task.checkCancellation()
                    let response: ViewerResponse
                    if let request = ViewerRequest(data, origin: origin) {
                        response = await reply(request)
                    } else {
                        response = ViewerResponse("400 Bad Request")
                    }
                    try await connection.send(response.bytes, endOfStream: true)
                } catch {
                    // A dropped browser tab must never stop the listener.
                }
            }
            _ = await group.next()
            group.cancelAll()
        }
    }
}
