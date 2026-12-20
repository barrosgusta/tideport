// SPDX-License-Identifier: GPL-2.0-or-later
// Replaces the entry point in a temporary build only. No session, monitors or real profiles.
import AppKit
import SwiftUI
import TransferCore

private final class SamplePanel: NSWindow {
    override var canBecomeKey: Bool { true }
}

@main @MainActor
final class DocumentationApp: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = DocumentationApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        Task {
            defer { NSApp.terminate(nil) }
            do {
                try await capture(in: directory)
            } catch {
                try? String(describing: error).write(
                    to: directory.appending(path: "error.txt"), atomically: true, encoding: .utf8)
            }
        }
    }

    private func capture(in directory: URL) async throws {
        let library = try sampleLibrary()
        let (rule, folder) = makeSampleRules()
        library.automation.rules = [rule, folder]
        var preferences = await library.engine.preferences
        preferences.rssProcessingEnabled = true
        library.preferences = preferences
        library.showSpeeds = true
        let root = LibraryView(library: library)
            .environment(\.locale, Locale(identifier: "en_US"))
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        var window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1140, height: 774),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.toolbarStyle = .unified
        window.title = "Tideport"
        window.contentViewController = host
        defer { window.close() }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window.makeKey()
        for _ in 0..<40 where !window.isKeyWindow {
            try await Task.sleep(for: .milliseconds(100))
        }
        func pair(_ name: String, width: CGFloat, height: CGFloat) async throws {
            let size = CGSize(width: width, height: height)
            window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
            window.center()
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                window.appearance = NSAppearance(named: appearance)
                window.makeFirstResponder(nil)
                try await Task.sleep(for: .seconds(1))
                guard NSApp.isActive, window.isVisible, window.isKeyWindow, window.windowNumber > 0,
                    window.backingScaleFactor == 2, window.frame.width == size.width,
                    abs(window.frame.height - size.height) <= (name == "connection" ? 8 : 0)
                else {
                    throw EngineFailure.rejected(
                        "Expected an active 2× window. Visible \(window.isVisible), key \(window.isKeyWindow), active \(NSApp.isActive), scale \(window.backingScaleFactor), frame \(window.frame)."
                    )
                }
                let output = directory.appending(path: "\(name)-\(mode).png")
                let request = output.appendingPathExtension("window")
                try String(window.windowNumber).write(to: request, atomically: true, encoding: .utf8)
                for _ in 0..<100 where FileManager.default.fileExists(atPath: request.path) {
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard let png = NSBitmapImageRep(data: try Data(contentsOf: output)),
                    png.hasAlpha, png.pixelsWide > Int(width * 2), png.pixelsHigh > Int(height * 2)
                else {
                    throw EngineFailure.rejected(
                        "Expected a transparent PNG with the native window shadow for \(name)-\(mode).")
                }
            }
        }
        try await pair("transfers", width: 1140, height: 774)
        library.showSpeeds = false
        try await pair("transfers-narrow", width: 770, height: 700)
        library.section = .automation
        try await pair("automation", width: 960, height: 700)

        // Host the same menu content in a capturable panel without installing
        // a second status item or reading the user's menu bar preferences.
        let libraryWindow = window
        defer { libraryWindow.close() }
        let menu = NSHostingController(
            rootView: MenuPanel(library: library)
                .environment(\.locale, Locale(identifier: "en_US"))
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                .background(.regularMaterial, in: .rect(cornerRadius: 22))
                .clipShape(.rect(cornerRadius: 22)))
        let size = menu.view.fittingSize
        menu.sizingOptions = []
        let panel = SamplePanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.contentViewController = menu
        window = panel
        window.center()
        window.makeKeyAndOrderFront(nil)
        libraryWindow.orderOut(nil)
        try await pair("menu-bar", width: 300, height: ceil(size.height))
        panel.close()

        preferences.networkInterface = "utun4"
        preferences.listenPort = 52100
        library.preferences = preferences
        library.network = .unavailable("utun4")
        library.version = "2.1.3"
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 570),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.toolbarStyle = .expanded
        window.title = "Connection"
        let settings = NSHostingController(
            rootView: SettingsForm(library: library, draft: preferences, tab: 3)
                .environment(\.locale, Locale(identifier: "en_US")))
        settings.sizingOptions = []
        window.contentViewController = settings
        window.center()
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(400))
        try await pair("connection", width: 620, height: 664)
    }
}
