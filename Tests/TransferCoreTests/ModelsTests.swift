// SPDX-License-Identifier: GPL-2.0-or-later
import Testing

@testable import TransferCore

@Test func validatesInput() {
    #expect(Addition.accepts("https://example.org/sample.torrent"))
    #expect(Addition.accepts("magnet:?xt=urn:btih:1234567890123456789012345678901234567890"))
    #expect(!Addition.accepts("file:///etc/hosts"))
    #expect(!Addition.accepts("https://example.org/one\nhttps://example.org/two"))
    #expect(!Addition.accepts("magnet:?dn=Name"))
    #expect(!Addition.accepts("magnet:?xt=urn:btih:123"))
    #expect(Addition.accepts("magnet:?xt=urn:btih:" + String(repeating: "Q", count: 32)))
    #expect(Addition.accepts("magnet:?xt=urn:btmh:1220" + String(repeating: "e", count: 64)))
}
