// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import SwiftUI
import TransferCore
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var library: Library?
    var showWindow: (() -> Void)?
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAtLogin = Self.isLoginLaunch()
        DesktopIntegration.registerNotifications(delegate: self)
    }

    private static func isLoginLaunch() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
            event.eventID == AEEventID(kAEOpenApplication)
        else { return false }
        let key = AEKeyword(keyAELaunchedAsLogInItem)
        return event.paramDescriptor(forKeyword: key) != nil
            || event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == key
    }

    private var pendingNotification: (String, Bool)?
    func deliverPendingNotification() {
        guard let library, library.ready, let (id, reveal) = pendingNotification else { return }
        pendingNotification = nil
        if reveal, let row = library.torrents.first(where: { $0.id == id }), let url = row.localURL() {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            showWindow?()
            if !id.isEmpty { library.focus(id) }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.content.userInfo["id"] as? String ?? ""
        let action = response.actionIdentifier
        await MainActor.run {
            pendingNotification = (id, action == DesktopIntegration.revealAction)
            deliverPendingNotification()
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let library, library.ready else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add("Show Transfers", #selector(openTransfers))
        add("Add Magnet…", #selector(addMagnet))
        menu.addItem(.separator())
        add("Pause All", #selector(pauseAll))
        add("Resume All", #selector(resumeAll))
        add("Alternative Speed Limits", #selector(toggleLimits))
        menu.items.last?.state = library.alternate ? .on : .off
        return menu
    }
    @objc private func openTransfers() { showWindow?() }
    @objc private func addMagnet() {
        showWindow?()
        library?.addLink()
    }
    @objc private func pauseAll() {
        if let library { library.act(.stop, on: library.torrents.filter { !$0.stopped }) }
    }
    @objc private func resumeAll() {
        if let library { library.act(.start, on: library.torrents.filter(\.stopped)) }
    }
    @objc private func toggleLimits() { library?.perform { try await $0.toggleLimits() } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if (launchedAtLogin || Self.isLoginLaunch())
            && UserDefaults.standard.bool(forKey: "backgroundTransfers")
            && UserDefaults.standard.bool(forKey: "noticeShown")
        {
            NSApp.hide(nil)
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didWakeNotification, NSWorkspace.didMountNotification,
            NSWorkspace.willUnmountNotification, NSWorkspace.didUnmountNotification,
        ] {
            center.addObserver(self, selector: #selector(resumeTransfers(_:)), name: name, object: nil)
        }
    }

    @objc private func resumeTransfers(_ notification: Notification) {
        if notification.name == NSWorkspace.willUnmountNotification
            || notification.name == NSWorkspace.didUnmountNotification,
            let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
        {
            let departing = notification.name == NSWorkspace.willUnmountNotification
            Task {
                await library?.volumeLeaving(url.path)
                if !departing { await library?.resume() }
            }
        } else {
            Task { await library?.resume() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await library?.refresh() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: "backgroundTransfers")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let library else { return .terminateNow }
        Task {
            if let failure = await library.shutdown() {
                let alert = NSAlert()
                alert.messageText = "Couldn’t save all transfer progress"
                alert.informativeText =
                    failure + " Tideport will use the last saved progress when you reopen it."
                alert.runModal()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main struct TideportApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = Library()
    @AppStorage("backgroundTransfers") private var background = false
    @AppStorage("inspector") private var inspecting = false
    @AppStorage("noticeShown") private var accepted = false
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Tideport", id: "transfers") {
            Group {
                if !accepted {
                    WelcomeView(accepted: $accepted)
                } else if let failure = library.failure {
                    ContentUnavailableView {
                        Label("Engine Unavailable", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(failure)
                    } actions: {
                        if library.reconnectAttempts <= 3 {
                            ProgressView("Reconnecting…").controlSize(.small)
                        }
                        Button("Try Again") { Task { await library.retry() } }
                    }
                } else if library.ready {
                    LibraryView(library: library)
                } else {
                    ProgressView("Restoring transfers…")
                }
            }
            .frame(minWidth: LibraryView.minimumWindowWidth, minHeight: 520)
            .task(id: accepted) {
                delegate.library = library
                delegate.showWindow = { [openWindow] in
                    openWindow(id: "transfers")
                    NSApp.activate()
                }
                guard accepted else { return }
                library.startMonitoring()
            }
            .onChange(of: library.ready) { _, _ in delegate.deliverPendingNotification() }
            .onOpenURL { url in
                openWindow(id: "transfers")
                library.receive(url)
            }
        }
        .defaultSize(width: 1140, height: 774)
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
            if #available(macOS 27.3, *) {
                InspectorCommands()
            } else {
                CommandGroup(after: .sidebar) {
                    Toggle("Inspector", isOn: $inspecting)
                        .keyboardShortcut("i", modifiers: [.command, .option])
                        .disabled(!library.ready)
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Create Torrent…", systemImage: "doc.badge.gearshape") { library.creator = true }
                    .keyboardShortcut("n").disabled(!library.ready || library.addition != nil)
                Button("Open Torrent…", systemImage: "doc.badge.plus") { library.openFiles() }
                    .keyboardShortcut("o").disabled(!library.ready || library.addition != nil)
                Button("Add Link…", systemImage: "link") { library.addLink() }
                    .keyboardShortcut("l").disabled(!library.ready || library.addition != nil)
                Button("Refresh Transfers", systemImage: "arrow.clockwise") {
                    Task { await library.refresh(reset: true) }
                }
                .keyboardShortcut("r").disabled(!library.ready)
            }
            CommandMenu("Transfers") {
                Toggle("Transfer Speeds", isOn: $library.showSpeeds)
                    .keyboardShortcut("s", modifiers: [.command, .option]).disabled(!library.ready)
                Divider()
                TransferActions(library: library, rows: library.selected)
                    .disabled(!library.ready || library.selected.isEmpty)
                Divider()
                Button("Start All") { library.act(.start, on: library.torrents) }
                    .disabled(!library.ready || library.torrents.isEmpty)
                Button("Stop All") { library.act(.stop, on: library.torrents) }
                    .disabled(!library.ready || library.torrents.isEmpty)
            }
        }

        Settings { PreferencesView(library: library) }.windowToolbarStyle(.expanded)
        MenuBarExtra("Tideport", systemImage: "arrow.up.arrow.down.circle", isInserted: $background) {
            MenuPanel(library: library)
        }.menuBarExtraStyle(.window)
    }
}

struct WelcomeView: View {
    @Binding var accepted: Bool

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Welcome to Tideport").font(.largeTitle.bold())
            Text(
                "This build keeps its own library and settings. You can choose a download folder when adding a torrent."
            )
            .foregroundStyle(.secondary)
            GroupBox {
                Label("File Sharing", systemImage: "arrow.up.arrow.down.circle").font(.headline)
                Text(
                    "When you run a torrent, other people can download its data from you. You are responsible for any content you share."
                )
                .padding(.top, 4)
            }
            HStack {
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
                Button("Continue") { accepted = true }.keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }.multilineTextAlignment(.center).frame(maxWidth: 460).padding(32)
    }
}
