import ActionsWatcherCore
import AppKit
import Combine
import SwiftUI
import UserNotifications

@main
struct ActionsWatcherApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private var store: MonitorStore!
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var settings: SettingsWindow!
    private var subscriptions = Set<AnyCancellable>()
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = ProcessInfo.processInfo.arguments
        let preview = arguments.firstIndex(of: "--preview")
        store = MonitorStore(demo: arguments.contains("--demo") || preview != nil)
        if let preview, arguments.indices.contains(preview + 1) {
            renderPreviews(to: URL(fileURLWithPath: arguments[preview + 1], isDirectory: true))
            NSApplication.shared.terminate(nil)
            return
        }
        UNUserNotificationCenter.current().delegate = self
        Notifier.registerActions()
        settings = SettingsWindow(store: store)
        store.openSettings = { [weak self] pane in
            guard let self else { return }
            popover.performClose(nil); settings.show(pane)
        }
        installMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.delegate = self
        let host = NSHostingController(rootView: RootView(store: store))
        // The popover grows and shrinks with its content.
        host.sizingOptions = .preferredContentSize
        host.view.layoutSubtreeIfNeeded()
        popover.contentViewController = host
        // The panel paints its own background up to the arrow, so it stays readable over any window.
        popover.hasFullSizeContent = true
        store.$theme.sink { NSApplication.shared.appearance = $0.appearance }.store(in: &subscriptions)
        // By default a popover copies the menu bar, which can be dark in light mode because of the wallpaper.
        NSApplication.shared.publisher(for: \.effectiveAppearance).sink { [popover] in popover.appearance = $0 }.store(in: &subscriptions)
        store.objectWillChange.debounce(for: .milliseconds(50), scheduler: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor in self?.updateStatusItem() }
        }.store(in: &subscriptions)
        updateStatusItem()
        let center = NSWorkspace.shared.notificationCenter
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.store.setSuspended(true) }
        }
        wakeObserver = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.store.setSuspended(false); await self?.store.refresh(force: true) }
        }
        if store.isDemo { showPopover() }
        else {
            Task {
                await store.restoreSession()
                if !store.isConnected { showPopover() }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showPopover(); return true }

    @objc private func togglePopover() {
        if NSApplication.shared.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Abrir ActionsWatcher", action: #selector(showFromMenu), keyEquivalent: "")
            if store.isConnected { menu.addItem(withTitle: "Ajustes…", action: #selector(showSettings), keyEquivalent: ",") }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Salir de ActionsWatcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if popover.isShown { popover.performClose(nil) }
        else { showPopover() }
    }

    @objc private func showFromMenu() { showPopover() }

    @objc private func showSettings() { if store.isConnected { store.openSettings(.general) } }
    @objc private func refreshNow() { Task { await store.refresh(force: true) } }
    @objc private func showNow() { showTab(.now) }
    @objc private func showHistory() { showTab(.history) }
    @objc private func findRuns() { showTab(.history); store.wantsSearchFocus = true }
    @objc private func closeFront() {
        if popover.isShown { popover.performClose(nil) } else { NSApplication.shared.keyWindow?.performClose(nil) }
    }

    private func showTab(_ tab: DashboardTab) {
        guard store.isConnected, store.screen == .dashboard else { return }
        if !popover.isShown { showPopover() }
        store.closeRun(); store.tab = tab
    }

    /// The menu is never visible, but macOS takes every keyboard shortcut from it, even paste and select all.
    private func installMainMenu() {
        func submenu(_ title: String, _ items: [(String, Selector, String)], target: AnyObject? = nil) -> NSMenuItem {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = target }
            let item = NSMenuItem(); item.submenu = menu
            return item
        }
        let app = submenu("ActionsWatcher", [("Ajustes…", #selector(showSettings), ",")], target: self)
        app.submenu?.addItem(withTitle: "Salir de ActionsWatcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let menu = NSMenu()
        menu.addItem(app)
        menu.addItem(submenu("Edición", [
            ("Deshacer", Selector(("undo:")), "z"), ("Cortar", #selector(NSText.cut(_:)), "x"), ("Copiar", #selector(NSText.copy(_:)), "c"),
            ("Pegar", #selector(NSText.paste(_:)), "v"), ("Seleccionar todo", #selector(NSText.selectAll(_:)), "a")
        ]))
        menu.addItem(submenu("Visualización", [
            ("Actualizar", #selector(refreshNow), "r"), ("Buscar", #selector(findRuns), "f"), ("Ahora", #selector(showNow), "1"),
            ("Historial", #selector(showHistory), "2"), ("Cerrar", #selector(closeFront), "w")
        ], target: self))
        NSApplication.shared.mainMenu = menu
    }

    private func showPopover(keepingRun: Bool = false, attempts: Int = 20) {
        guard let button = statusItem?.button else { return }
        // Right after launch the menu bar has not placed the icon yet, and the popover would not open or would open in a corner.
        guard let anchor = button.window, let screen = anchor.screen, anchor.frame.height > 0, anchor.frame.minY > screen.frame.midY else {
            guard attempts > 0 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                showPopover(keepingRun: keepingRun, attempts: attempts - 1)
            }
            return
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        // Always open on what matters now, not on the last run someone looked at.
        if !popover.isShown, !keepingRun, store.isConnected {
            store.closeRun(); store.tab = .now
            if !store.selectedRepositories.isEmpty { store.screen = .dashboard }
        }
        store.isPanelVisible = true
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        Task { await store.refresh(force: true); await store.updateNotificationStatus() }
    }

    func popoverDidClose(_ notification: Notification) { store.isPanelVisible = false }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        // Each state has its own silhouette, because the menu bar has no color to tell them apart.
        let urgent = store.urgentCount, turns = store.turns.filter(\.isRelease).count, active = store.activeCount
        let symbol: String, count: Int
        switch store.summary(turns: turns) {
        case .failures(let failures): (symbol, count) = ("exclamationmark.triangle.fill", failures)
        case .signedOut: (symbol, count) = ("person.crop.circle.badge.exclamationmark", 0)
        case .offline, .partial: (symbol, count) = ("icloud.slash", 0)
        case .turns(let releases): (symbol, count) = ("arrow.up.square.fill", releases)
        case .retrying, .running: (symbol, count) = ("arrow.triangle.branch", active)
        case .calm, .empty: (symbol, count) = ("arrow.triangle.branch", 0)
        }
        // Without an account there is nothing to watch, and macOS shows that as a dimmed icon.
        button.appearsDisabled = !store.isConnected
        var details: [String] = []
        if urgent > 0 { details.append("\(counted(urgent, "fallo", "fallos")) por atender") }
        if turns > 0 { details.append("\(counted(turns, "release espera", "releases esperan")) por ti") }
        if active > 0 { details.append("\(active) en curso") }
        if store.hasSyncTrouble { details.append("sincronización pendiente") }
        if details.isEmpty { details.append(store.isConnected ? "nada pendiente" : "conectar GitHub") }
        let description = "ActionsWatcher: " + details.joined(separator: ", ")
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        button.title = count > 0 ? " \(count)" : ""
        button.toolTip = description
        button.setAccessibilityLabel(description)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let key = info["key"] as? String, url = (info["url"] as? String).flatMap(URL.init(string:))
        let action = response.actionIdentifier
        await MainActor.run { handleNotification(action: action, key: key, url: url) }
    }

    private func handleNotification(action: String, key: String?, url: URL?) {
        switch action {
        case UNNotificationDismissActionIdentifier: return
        case Notifier.Action.github: if let url { openGitHub(url) }
        case Notifier.Action.claude:
            if let key, let record = store.record(forKey: key) { Task { await store.fixWithClaude(record) } }
            else if let url { openGitHub(url) }
        default:
            if let key {
                if store.open(key: key) { showPopover(keepingRun: true) } else if let url { openGitHub(url) }
            } else if let url { openGitHub(url) } else { showPopover() }
        }
    }

    private func renderPreviews(to directory: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Every scene in both appearances, at the size the popover would take.
            func scene(_ name: String, _ view: some View) throws {
                for (suffix, appearance) in [("", NSAppearance.Name.darkAqua), ("-light", .aqua)] {
                    try render(view, appearance: appearance, to: directory.appendingPathComponent("\(name)\(suffix).png"))
                }
            }
            try scene("dashboard", RootView(store: store))
            store.dismiss(store.attention[0])
            try scene("undo", RootView(store: store))
            store.tab = .history
            try scene("history-dismissed", RootView(store: store))
            store.enterDemo(); store.tab = .history
            try scene("history", RootView(store: store))
            store.showCalmDemo(); store.tab = .now
            try scene("calm", RootView(store: store))
            store.enterDemo()
            store.selectedRun = store.records.first; store.jobs = DemoContent.jobs
            try scene("detail", RootView(store: store))
            store.selectedRun = store.records.first { $0.run.state == .failure }; store.jobs = DemoContent.failedJobs
            try scene("detail-failure", RootView(store: store))
            store.selectedRun = store.records.first { $0.run.state == .queued }; store.jobs = []
            try scene("detail-waiting", RootView(store: store))
            store.enterDemo(); store.screen = .repositories
            try scene("setup-repositories", RootView(store: store))
            try scene("onboarding", RootView(store: MonitorStore()))
            let size = SettingsWindow.size
            try scene("settings-general", GeneralSettings(store: store).frame(width: size.width, height: size.height))
            try scene("settings-repositories", RepositorySettings(store: store).frame(width: size.width, height: size.height))
            try scene("settings-notifications", NotificationSettings(store: store).frame(width: size.width, height: size.height))
            try scene("settings-claude", ClaudeSettings(store: store).frame(width: size.width, height: size.height))

            let motionProbe = ActivityGlyph(state: .running, size: 60, reduceMotionOverride: false)
                .frame(width: 120, height: 120)
                .environment(\.panelIsActive, true)
            try render(motionProbe, to: directory.appendingPathComponent("motion-1.png"),
                additionalFrame: directory.appendingPathComponent("motion-2.png"))
            let reducedMotionProbe = ActivityGlyph(state: .running, size: 60, reduceMotionOverride: true)
                .frame(width: 120, height: 120).environment(\.panelIsActive, true)
            try render(reducedMotionProbe,
                to: directory.appendingPathComponent("reduced-motion-1.png"),
                additionalFrame: directory.appendingPathComponent("reduced-motion-2.png"))
            let pausedMotionProbe = ActivityGlyph(state: .running, size: 60, reduceMotionOverride: false)
                .frame(width: 120, height: 120).environment(\.panelIsActive, false)
            try render(pausedMotionProbe,
                to: directory.appendingPathComponent("paused-motion-1.png"),
                additionalFrame: directory.appendingPathComponent("paused-motion-2.png"))
        } catch {
            FileHandle.standardError.write(Data("Preview error: \(error.localizedDescription)\n".utf8))
        }
    }

    private func render(_ view: some View, appearance: NSAppearance.Name = .darkAqua, to url: URL, additionalFrame: URL? = nil) throws {
        // Render through AppKit so native text fields, scroll views and switches are included.
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        // The height settles after the content is measured.
        for _ in 0..<3 {
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: .now.addingTimeInterval(0.1))
        }
        window.displayIfNeeded()
        func capture(to destination: URL) throws {
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw GitHubError.invalidResponse }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else { throw GitHubError.invalidResponse }
            try data.write(to: destination)
        }
        try capture(to: url)
        if let additionalFrame {
            RunLoop.current.run(until: .now.addingTimeInterval(0.45))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try capture(to: additionalFrame)
        }
        window.close()
    }
}
