// swift-tools-version: 6.4
import Foundation
import PackageDescription

// Local unpacked bottles can also live under .deps/ for isolated development.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
func prefix(_ name: String) -> String {
    let local = root.appending(path: ".deps/\(name)").path
    return FileManager.default.fileExists(atPath: local) ? local : "/opt/homebrew/opt/\(name)"
}
let lib = prefix("libtorrent-rasterbar") + "/lib"
let includes = ["libtorrent-rasterbar", "boost", "openssl"].map { "-I" + prefix($0) + "/include" }
let defines = [
    "TORRENT_LINKING_SHARED", "BOOST_ASIO_NO_DEPRECATED", "BOOST_SYSTEM_USE_UTF8",
    "TORRENT_ABI_VERSION=2", "TORRENT_USE_OPENSSL", "TORRENT_USE_LIBCRYPTO", "TORRENT_SSL_PEERS",
    "OPENSSL_NO_SSL2", "OPENSSL_NO_SSL3", "OPENSSL_NO_TLS1", "OPENSSL_NO_TLS1_1", "OPENSSL_NO_DTLS1",
]
let package = Package(
    name: "Tideport",
    platforms: [.macOS(.v27)],
    products: [.executable(name: "Tideport", targets: ["Tideport"])],
    targets: [
        .target(
            name: "TorrentBridge",
            cxxSettings: [
                .unsafeFlags(includes + defines.map { "-D" + $0 } + ["-fobjc-arc", "-fexceptions"])
            ],
            linkerSettings: [
                .linkedLibrary("torrent-rasterbar"),
                .unsafeFlags([
                    "-L" + lib, "-Xlinker", "-rpath", "-Xlinker", lib,
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                ]),
            ]),
        .target(name: "TransferCore", dependencies: ["TorrentBridge"]),
        .executableTarget(
            name: "Tideport", dependencies: ["TransferCore"], resources: [.copy("RemoteWeb")]),
        .testTarget(name: "TransferCoreTests", dependencies: ["TransferCore"]),
        .testTarget(name: "TideportTests", dependencies: ["Tideport", "TransferCore"]),
    ],
    cxxLanguageStandard: .cxx20
)
