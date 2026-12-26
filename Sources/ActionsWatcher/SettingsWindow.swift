import AppKit
import SwiftUI

/// A standard macOS settings window: a toolbar with one tab per pane.
@MainActor
final class SettingsWindow {
    static let size = NSSize(width: 520, height: 440)
    private let store: MonitorStore
    private var window: NSWindow?
    private let tabs = NSTabViewController()

    init(store: MonitorStore) { self.store = store }

    func show(_ pane: SettingsPane) {
        let window = window ?? makeWindow()
        tabs.selectedTabViewItemIndex = pane.rawValue
        store.errorMessage = nil
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    private func makeWindow() -> NSWindow {
        tabs.tabStyle = .toolbar
        // In the order of SettingsPane.
        add("General", "gearshape", GeneralSettings(store: store))
        add("Repositorios", "square.stack.3d.up", RepositorySettings(store: store))
        add("Notificaciones", "bell.badge", NotificationSettings(store: store))
        add("Claude Code", "terminal", ClaudeSettings(store: store))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.setContentSize(Self.size)
        window.center()
        self.window = window
        return window
    }

    private func add(_ title: String, _ symbol: String, _ view: some View) {
        let host = NSHostingController(rootView: view.frame(width: Self.size.width, height: Self.size.height).tint(Theme.accent))
        host.title = title
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        tabs.addTabViewItem(item)
    }
}
