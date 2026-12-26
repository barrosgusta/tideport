// SPDX-License-Identifier: GPL-2.0-or-later
// Replaces the entry point in a temporary build only. No session, monitors or real profiles.
import AppKit
import SwiftUI
import TransferCore
import WebKit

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
        func capturePanel(_ name: String, width: CGFloat, content: some View) async throws {
            let menu = NSHostingController(
                rootView: content.frame(width: width)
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
            try await pair(name, width: width, height: ceil(size.height))
            panel.close()
        }
        try await capturePanel("menu-bar", width: 300, content: MenuPanel(library: library))
        let downloads = DownloadActivityState(
            rows: [
                .init(
                    name: "Fedora Workstation Live", percent: 73, detail: "5.3 MB/s · 1m 49s remaining",
                    paused: false, token: UUID().uuidString),
                .init(
                    name: "OpenStreetMap Brazil", percent: 42, detail: "Paused",
                    paused: true, token: UUID().uuidString),
            ], count: 5, percent: 61, privateMode: false)
        // Measure the unconstrained card first so the preview can't mask a content-dependent width.
        let card = DownloadCard(state: downloads, stale: false)
        let size = NSHostingController(rootView: card).view.fittingSize
        let single = DownloadActivityState(
            rows: [.init(name: "Download 1", percent: 8, detail: "Waiting for data")],
            count: 1, percent: 8, privateMode: true)
        let compactSize = NSHostingController(rootView: DownloadCard(state: single, stale: false))
            .view.fittingSize
        guard size.width == DownloadCard.preferredWidth, compactSize.width == size.width,
            compactSize.height < size.height
        else {
            throw EngineFailure.rejected("Unexpected Live Activity sizes: \(compactSize) and \(size).")
        }
        // Mirror the scale observed in the macOS 27.3 menu bar in the sample window.
        let scale: CGFloat = 0.8
        try await capturePanel(
            "live-activity", width: size.width * scale,
            content: card.frame(width: size.width, height: size.height)
                .scaleEffect(scale).frame(height: ceil(size.height * scale)))

        preferences.networkInterface = "utun4"
        preferences.listenPort = 52100
        library.preferences = preferences
        library.network = .unavailable("utun4")
        library.version = "2.1.3"
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 570),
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
        try await pair("connection", width: 720, height: 664)

        // Render the bundled dashboard in a disposable WebKit view with no network or pairing keys.
        library.network = .automatic
        library.torrents = Array(library.torrents.prefix(3))
        for index in library.torrents.indices {
            let row = library.torrents[index]
            library.torrents[index].remoteTarget = RemoteTarget(id: row.id, paused: row.stopped)
        }
        let sample = try JSONEncoder().encode(
            RemoteSnapshot(library, showNames: true, controls: RemoteCommands()))
        func asset(_ name: String) throws -> String {
            guard let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "RemoteWeb")
            else { throw EngineFailure.rejected("Missing viewer resource.") }
            return try String(contentsOf: url, encoding: .utf8)
        }
        let html = try asset("index.html")
            .replacingOccurrences(
                of: #"<link rel="stylesheet" href="/viewer.css">"#,
                with: "<style>\(try asset("viewer.css"))</style>"
            )
            .replacingOccurrences(of: #"<script defer src="/viewer.js"></script>"#, with: "")
        var config = WebPage.Configuration()
        config.websiteDataStore = .nonPersistent()
        let page = WebPage(configuration: config)
        window.toolbar = nil
        window.title = "Remote Viewer"
        let browser = NSHostingController(rootView: WebView(page))
        browser.sizingOptions = []
        window.contentViewController = browser
        window.center()
        window.makeKeyAndOrderFront(nil)
        for try await _ in page.load(html: html) {}
        let script =
            try asset("viewer.js") + """
                \nbyId("pair").hidden = true;
                byId("leave").hidden = false;
                render(JSON.parse(sample));
                byId("updated").textContent = "Updated 9:41 AM";
                """
        _ = try await page.callJavaScript(
            script, arguments: ["sample": String(decoding: sample, as: UTF8.self)])
        try await pair("remote-viewer", width: 440, height: 750)
    }
}
