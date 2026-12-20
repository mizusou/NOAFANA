import AppKit
import NotchCore
import SwiftUI

@MainActor
public final class NotchAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var settings: SettingsStore!
    private var mediaService: MediaRemoteService!
    private var hudMonitor: SystemHUDMonitor!
    private var fullscreenMonitor: FullscreenMonitor!
    private var coordinator: NotchCoordinator!
    private var panelController: NotchPanelController!

    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var observationTask: Task<Void, Never>?
    private var axObserver: NSObjectProtocol?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        settings = SettingsStore()
        mediaService = MediaRemoteService()
        hudMonitor = SystemHUDMonitor()
        fullscreenMonitor = FullscreenMonitor()
        coordinator = NotchCoordinator(
            settings: settings,
            mediaService: mediaService,
            hudMonitor: hudMonitor,
            fullscreenMonitor: fullscreenMonitor
        )
        panelController = NotchPanelController(coordinator: coordinator)

        coordinator.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        coordinator.onQuit = {
            NSApp.terminate(nil)
        }

        coordinator.start()
        panelController.start()
        syncMenuBarItem()
        observeSettings()
        observeAccessibilityChanges()

        if settings.replaceSystemHUD && !SystemHUDMonitor.isAccessibilityGranted {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                _ = SystemHUDMonitor.requestAccessibilityPermission()
                self?.coordinator?.syncHUDInterception()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        observationTask?.cancel()
        if let axObserver {
            DistributedNotificationCenter.default().removeObserver(axObserver)
            self.axObserver = nil
        }
        panelController?.stop()
        coordinator?.stop()
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        coordinator?.syncHUDInterception()
    }

    private func observeAccessibilityChanges() {
        axObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                self?.coordinator?.syncHUDInterception()
            }
        }
    }

    private func observeSettings() {
        // React to showMenuBarIcon changes using Observation tracking without polling.
        observationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = self.settings.showMenuBarIcon
                    } onChange: {
                        continuation.resume()
                    }
                }
                guard !Task.isCancelled else { return }
                self.syncMenuBarItem()
            }
        }
    }

    private func syncMenuBarItem() {
        if settings.showMenuBarIcon {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                if let button = item.button {
                    let img = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "NOAFANA")
                    img?.isTemplate = true
                    button.image = img
                }
                item.menu = buildStatusMenu()
                statusItem = item
            }
        } else {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open NOAFANA", action: #selector(toggleExpanded), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettingsAction), keyEquivalent: ",")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit NOAFANA", action: #selector(quitAction), keyEquivalent: "q")
        for item in menu.items {
            item.target = self
        }
        return menu
    }

    @objc private func toggleExpanded() {
        if coordinator.isExpanded {
            coordinator.collapse()
        } else {
            coordinator.expand(byClick: true)
        }
    }

    @objc private func openSettingsAction() {
        openSettings()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    public func openSettings() {
        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = SettingsView(
            settings: settings,
            coordinator: coordinator,
            onDisplaySettingsChanged: { [weak self] in
                self?.panelController.refreshLayout()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 548),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "NOAFANA Settings"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.autorecalculatesKeyViewLoop = false
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 660, height: 548))
        window.center()
        window.delegate = self
        window.contentView = NSHostingView(rootView: view)

        settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === settingsWindow {
            // Release SwiftUI settings view hierarchy from RAM when closed.
            closing.contentView = nil
            settingsWindow = nil
        }
    }
}
