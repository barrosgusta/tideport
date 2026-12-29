// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import Foundation

// Run a disposable development bundle with a temporary home.
func run() throws {
    let bundle = URL(fileURLWithPath: CommandLine.arguments[1])
    guard Bundle(url: bundle)?.bundleIdentifier == "io.github.barrosgusta.Tideport.Dev" else {
        print("Smoke tests require a development bundle.")
        throw CocoaError(.executableRuntimeMismatch)
    }
    let executable = bundle.appending(path: "Contents/MacOS/Tideport")
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let output = folder.appending(path: "runtime.log")
    try Data().write(to: output)
    let log = try FileHandle(forWritingTo: output)
    let child = Process()
    child.executableURL = executable
    child.arguments = ["-ApplePersistenceIgnoreState", "YES", "-noticeShown", "NO"]
    child.environment = [
        "PATH": "/usr/bin:/bin", "HOME": folder.path, "CFFIXED_USER_HOME": folder.path,
        "DYLD_PRINT_LIBRARIES": "1",
    ]
    child.standardError = log
    try child.run()
    defer { if child.isRunning { child.terminate() } }
    var app: NSRunningApplication? { NSRunningApplication(processIdentifier: child.processIdentifier) }
    for _ in 0..<100 where child.isRunning && app?.isFinishedLaunching != true {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    guard child.isRunning, app?.isFinishedLaunching == true else {
        print("child", child.isRunning, "NSApp", app as Any, "ready", app?.isFinishedLaunching as Any)
        print(try String(contentsOf: output, encoding: .utf8).suffix(1500))
        throw CocoaError(.executableLoad)
    }
    guard app?.terminate() == true else { throw CocoaError(.executableRuntimeMismatch) }
    for _ in 0..<100 where child.isRunning {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    try log.close()
    let loaded = try String(contentsOf: output, encoding: .utf8)
    for name in ["libtorrent-rasterbar.", "libcrypto.", "libssl."] {
        guard loaded.contains(bundle.lastPathComponent + "/Contents/Frameworks/" + name) else {
            print(loaded.split(separator: "\n").filter { $0.contains(name) })
            throw CocoaError(.fileNoSuchFile)
        }
    }
    guard !child.isRunning, child.terminationStatus == 0,
        !loaded.contains("/Qt"), !loaded.contains("libQt"), !loaded.contains("/opt/homebrew/")
    else {
        throw CocoaError(.executableRuntimeMismatch)
    }
    print("Tideport launched and quit cleanly with bundled libraries and no Qt.")
}
do { try run() } catch {
    print(error)
    exit(1)
}
