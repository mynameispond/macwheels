import AppKit
import MacWheelsCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let settingsLocation: SettingsStore.Location
    private var model: AppModel?
    private var statusItem: NSStatusItem?
    private var statusRow: NSMenuItem?
    private var pauseRow: NSMenuItem?
    private var settingsWindow: NSWindow?
    private var timer: Timer?
    private var readiness: LaunchReadiness?

    init(settingsLocation: SettingsStore.Location) {
        self.settingsLocation = settingsLocation
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel(settingsLocation: settingsLocation)
        configureMenu()
        NotificationCenter.default.addObserver(
            self, selector: #selector(cancelWheel), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceNotifications.addObserver(
            self, selector: #selector(cancelWheel), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        workspaceNotifications.addObserver(
            self, selector: #selector(cancelWheel), name: NSWorkspace.willSleepNotification, object: nil
        )
        workspaceNotifications.addObserver(
            self, selector: #selector(recoverWheel), name: NSWorkspace.didWakeNotification, object: nil
        )
        timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            showSettings()
        }
        readiness = LaunchReadiness()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        readiness = nil
        timer?.invalidate()
        model?.stop()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model?.settingsWindowBecameKey()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refresh()
    }

    private func configureMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = NSImage(systemSymbolName: "circle.dotted.circle", accessibilityDescription: "MacWheels") {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "MacWheels"
        }
        item.button?.setAccessibilityLabel("MacWheels")

        let menu = NSMenu()
        menu.delegate = self
        statusRow = menu.addItem(withTitle: "MacWheels", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        pauseRow = menu.addItem(withTitle: "Pause", action: #selector(togglePause), keyEquivalent: "")
        pauseRow?.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MacWheels", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        refresh()
    }

    private func refresh() {
        guard let model else { return }
        model.refresh()
        statusRow?.title = model.statusLabel
        pauseRow?.title = model.paused ? "Resume" : "Pause"
        statusItem?.button?.toolTip = "MacWheels · \(model.statusLabel)"
    }

    @objc private nonisolated func cancelWheel() {
        DispatchQueue.main.async { [weak self] in
            self?.model?.cancelWheel()
        }
    }

    @objc private nonisolated func recoverWheel() {
        DispatchQueue.main.async { [weak self] in
            self?.model?.recoverWheel()
        }
    }

    @objc private func togglePause() {
        model?.togglePause()
        refresh()
    }

    @objc private func showSettings() {
        guard let model else { return }
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 690),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "MacWheels Settings"
            window.contentMinSize = NSSize(width: 535, height: 425)
            window.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }

        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        settingsWindow?.deminiaturize(nil)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
