// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import SwiftUI
import TransferCore
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var library: Library?
    var showWindow: (() -> Void)? {
        didSet {
            if pendingOpen, let showWindow {
                pendingOpen = false
                Task { showWindow() }
            }
        }
    }
    weak var transfersWindow: NSWindow?

    func presentTransfers(using openWindow: OpenWindowAction) {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if NSApp.isHidden { NSApp.unhide(nil) }
        if let window = transfersWindow, window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "transfers")
        }
        NSApp.activate()
        // Menu tracking can restore focus to the previously active window
        // after the action returns. Finish ordering on the next run loop.
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.transfersWindow, window.isVisible else { return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            self?.activateIfNeeded(window)
        }
    }

    private var activating = false

    // After a transition out of accessory mode the previously active app
    // can keep focus. Ask Launch Services to activate this running bundle.
    private func activateIfNeeded(_ window: NSWindow) {
        guard !NSApp.isActive, !activating, library?.shuttingDown == false,
            let url = NSRunningApplication.current.bundleURL, url.pathExtension == "app"
        else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = false
        config.activates = true
        config.promptsUserIfNeeded = false
        activating = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) {
            [weak self, weak window] app, _ in
            Task { @MainActor in
                guard let self else { return }
                self.activating = false
                if app?.processIdentifier == ProcessInfo.processInfo.processIdentifier, let window,
                    window.isVisible
                {
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    private var pendingOpen = false
    private var transfersOpen = false
    private var settingsOpen = false

    func settingsVisibility(_ visible: Bool) {
        settingsOpen = visible
        updateDock()
    }

    func updateDock(windowOpen: Bool? = nil) {
        if let windowOpen { transfersOpen = windowOpen }
        let defaults = UserDefaults.standard
        let policy = Self.dockPolicy(
            background: defaults.bool(forKey: "backgroundTransfers"),
            hideDock: defaults.bool(forKey: "hideDockWhenClosed"),
            windowOpen: transfersOpen, settingsOpen: settingsOpen)
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    static func dockPolicy(background: Bool, hideDock: Bool, windowOpen: Bool, settingsOpen: Bool = false)
        -> NSApplication.ActivationPolicy
    {
        background && hideDock && !windowOpen && !settingsOpen ? .accessory : .regular
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !activating else { return false }
        guard let showWindow else { return true }
        showWindow()
        return false
    }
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
        // A background-enabled launch suppresses automatic window creation. Only
        // an explicit launch should put the transfer window on screen.
        if UserDefaults.standard.bool(forKey: "backgroundTransfers")
            && UserDefaults.standard.bool(forKey: "noticeShown")
        {
            if launchedAtLogin || Self.isLoginLaunch() {
                updateDock()
            } else if let showWindow {
                Task { showWindow() }
            } else {
                pendingOpen = true
            }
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
            let failure = await library.shutdown()
            await LiveDownloads.stop()
            if let failure {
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

private struct TransferWindowReader: NSViewRepresentable {
    let delegate: AppDelegate
    final class Anchor: NSView {
        weak var owner: AppDelegate?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { owner?.transfersWindow = window }
        }
    }
    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.owner = delegate
        return view
    }
    func updateNSView(_ view: Anchor, context: Context) {}
}

@main struct TideportApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = Library()
    @AppStorage("backgroundTransfers") private var background = false
    @AppStorage("hideDockWhenClosed") private var hideDock = false
    @AppStorage("hideTransferNames") private var hideNames = false
    @AppStorage("showLiveDownloads") private var live: Bool?
    @AppStorage("menuBarSpeeds") private var menuSpeeds = false
    @AppStorage("inspector") private var inspecting = false
    @AppStorage("noticeShown") private var accepted = false
    @Environment(\.openWindow) private var openWindow

    private var liveEnabled: Bool {
        accepted && live == true && LiveDownloads.supported && LiveDownloads.controls.authorized
    }

    private var liveState: DownloadSnapshot? {
        guard liveEnabled else {
            return nil
        }
        return DownloadSnapshot(
            library: library, hideNames: hideNames, paused: LiveDownloads.controls.paused,
            retaining: LiveDownloads.controls.retained)
    }

    var body: some Scene {
        Window("Tideport", id: "transfers") {
            ZStack {
                if !accepted {
                    WelcomeView(accepted: $accepted, live: $live)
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
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if live == nil && LiveDownloads.supported && LiveDownloads.controls.authorized {
                                HStack(spacing: 10) {
                                    Image(systemName: "arrow.down.circle").foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Track downloads with Live Activities").fontWeight(.medium)
                                        Text(
                                            hideNames
                                                ? "See progress and pause downloads in the menu bar."
                                                : "See download names, progress and pause controls in the menu bar."
                                        )
                                        .font(.callout).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Not Now") { live = false }
                                    Button("Enable") { live = true }.buttonStyle(.borderedProminent)
                                }.padding(12).background(.bar)
                            }
                        }
                } else {
                    ProgressView("Restoring transfers…")
                }
            }
            .frame(minWidth: LibraryView.minimumWindowWidth, minHeight: 520)
            .background(TransferWindowReader(delegate: delegate))
            .onAppear { delegate.updateDock(windowOpen: true) }
            .onDisappear { delegate.updateDock(windowOpen: false) }
            .onOpenURL { url in
                if url.scheme == DownloadLink.scheme {
                    LiveDownloads.open(url) { id in
                        delegate.showWindow?()
                        library.focus(id)
                    }
                    return
                }
                openWindow(id: "transfers")
                library.receive(url)
            }
        }
        .defaultLaunchBehavior(accepted && background ? .suppressed : .automatic)
        .restorationBehavior(accepted && background ? .disabled : .automatic)
        .onChange(of: accepted, initial: true) {
            delegate.library = library
            let controller = delegate
            delegate.showWindow = { [weak controller, openWindow] in
                controller?.presentTransfers(using: openWindow)
            }
            if accepted {
                LiveDownloads.observe(library)
                library.startMonitoring()
            }
        }
        .onChange(of: library.ready) { delegate.deliverPendingNotification() }
        .onChange(of: liveState, initial: true) { _, state in
            if accepted { LiveDownloads.submit(state) }
        }
        .onChange(of: hideDock) { delegate.updateDock() }
        // Keep the user's Settings window and any unsaved edits in front.
        // Returning to regular Dock mode already gives access to Transfers.
        .onChange(of: background) { delegate.updateDock() }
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
                Button("Create Torrent…", systemImage: "doc.badge.gearshape") {
                    delegate.showWindow?()
                    library.creator = true
                }
                .keyboardShortcut("n").disabled(!library.ready || library.addition != nil)
                Button("Open Torrent…", systemImage: "doc.badge.plus") {
                    delegate.showWindow?()
                    library.openFiles()
                }
                .keyboardShortcut("o").disabled(!library.ready || library.addition != nil)
                Button("Add Link…", systemImage: "link") {
                    delegate.showWindow?()
                    library.addLink()
                }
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

        Settings {
            PreferencesView(library: library)
                .onAppear { delegate.settingsVisibility(true) }
                .onDisappear { delegate.settingsVisibility(false) }
        }.windowToolbarStyle(.expanded)
        MenuBarExtra(isInserted: insertion(.commands)) {
            TransferMenu(library: library) { delegate.showWindow?() }
        } label: {
            statusLabel
        }.menuBarExtraStyle(.menu)
        MenuBarExtra(isInserted: insertion(.dashboard)) {
            MenuPanel(library: library, hideNames: hideNames) { delegate.showWindow?() }
        } label: {
            statusLabel
        }.menuBarExtraStyle(.window)
    }

    // Scene styles have different concrete types. Only insert the current one.
    private func insertion(_ mode: TransferMenuMode) -> Binding<Bool> {
        let selected = TransferMenuMode(background: background, liveEnabled: liveEnabled)
        return Binding(
            get: { selected == mode },
            set: { inserted in
                if !inserted && selected == mode { background = false }
            })
    }

    @ViewBuilder private var statusLabel: some View {
        let status = MenuBarStatus(
            library: library, showSpeeds: menuSpeeds,
            activityVisible: LiveDownloads.controls.visible)
        Image(systemName: status.symbol).accessibilityLabel("Tideport")
        if !status.text.isEmpty { Text(verbatim: status.text).monospacedDigit() }
    }
}

struct WelcomeView: View {
    @Binding var accepted: Bool
    @Binding var live: Bool?
    @State private var offerLive = false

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
            if LiveDownloads.supported && live == nil {
                Toggle("Show download names and progress in a Live Activity", isOn: $offerLive)
            }
            HStack {
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
                Button("Continue") {
                    if LiveDownloads.supported && live == nil { live = offerLive }
                    accepted = true
                }.keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }.multilineTextAlignment(.center).frame(maxWidth: 460).padding(32)
    }
}
