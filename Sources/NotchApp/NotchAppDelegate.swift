import AppKit
import Foundation
import NotchCore

@MainActor
public final class NotchAppDelegate: NSObject, NSApplicationDelegate {
    private var settings: SettingsStore!
    private var mediaService: MediaRemoteService!
    private var hudMonitor: SystemHUDMonitor!
    private var fullscreenMonitor: FullscreenMonitor!
    private var coordinator: NotchCoordinator!
    private var panelController: NotchPanelController!

    private var statusItem: NSStatusItem?
    private var observationTask: Task<Void, Never>?
    private var axObserver: NSObjectProtocol?

    private var settingsProcess: Process?
    private var settingsStdinPipe: Pipe?
    private var settingsStdoutPipe: Pipe?
    private var settingsStdoutBuffer = Data()
    private static let newlineByte = Data([0x0A])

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
                self?.pushStatusToSettingsHelper()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        observationTask?.cancel()
        if let axObserver {
            DistributedNotificationCenter.default().removeObserver(axObserver)
            self.axObserver = nil
        }
        terminateSettingsHelper()
        panelController?.stop()
        coordinator?.stop()
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        coordinator?.syncHUDInterception()
        pushStatusToSettingsHelper()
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
                self?.pushStatusToSettingsHelper()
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

    // MARK: - Out-of-Process Settings Helper

    public func openSettings() {
        if let proc = settingsProcess, proc.isRunning {
            sendToSettingsHelper(MainToSettingsMessage(kind: .focus))
            return
        }

        guard let execURL = Bundle.main.executableURL else { return }

        let proc = Process()
        proc.executableURL = execURL
        proc.arguments = ["--settings"]

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        settingsStdoutBuffer.removeAll(keepingCapacity: false)

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor [weak self] in
                self?.consumeSettingsHelperChunk(chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.settingsStdoutPipe?.fileHandleForReading.readabilityHandler = nil
                self.settingsProcess = nil
                self.settingsStdinPipe = nil
                self.settingsStdoutPipe = nil
            }
        }

        do {
            try proc.run()
            settingsProcess = proc
            settingsStdinPipe = inPipe
            settingsStdoutPipe = outPipe
            pushStatusToSettingsHelper()
        } catch {
            proc.terminate()
        }
    }

    private func terminateSettingsHelper() {
        guard let proc = settingsProcess else { return }
        proc.terminationHandler = nil
        settingsStdoutPipe?.fileHandleForReading.readabilityHandler = nil
        settingsStdinPipe = nil
        settingsStdoutPipe = nil
        if proc.isRunning {
            proc.terminate()
        }
        settingsProcess = nil
        settingsStdoutBuffer.removeAll(keepingCapacity: false)
    }

    private func sendToSettingsHelper(_ message: MainToSettingsMessage) {
        guard let handle = settingsStdinPipe?.fileHandleForWriting,
              let line = SettingsIPC.encodeLine(message) else {
            return
        }
        try? handle.write(contentsOf: line)
    }

    private func pushStatusToSettingsHelper() {
        guard settingsProcess?.isRunning == true else { return }
        sendToSettingsHelper(MainToSettingsMessage(kind: .status, status: coordinator.statusSnapshot()))
    }

    private func consumeSettingsHelperChunk(_ chunk: Data) {
        settingsStdoutBuffer.append(chunk)
        while let range = settingsStdoutBuffer.range(of: Self.newlineByte) {
            let line = settingsStdoutBuffer.subdata(in: 0..<range.lowerBound)
            settingsStdoutBuffer.removeSubrange(0..<range.upperBound)
            guard !line.isEmpty,
                  let message = SettingsIPC.decode(SettingsToMainMessage.self, from: line) else {
                continue
            }
            handleSettingsHelperMessage(message)
        }
    }

    private func handleSettingsHelperMessage(_ message: SettingsToMainMessage) {
        switch message.kind {
        case .sync:
            guard let configData = message.configData else { return }
            let oldExternal = settings.showOnExternalDisplays
            let oldStyle = settings.externalDisplayStyle
            let oldExpandedW = settings.expandedWidth
            let oldExpandedH = settings.expandedHeight
            let oldCompactW = settings.compactWingWidth
            let oldCompactH = settings.compactHeightAdjust
            let oldHUDStyle = settings.hudStyle

            do {
                try settings.importConfigData(configData)
            } catch {
                return
            }

            if !settings.enableShelf && coordinator.expandedTab == .shelf {
                coordinator.expandedTab = .player
            }

            let displayChanged = oldExternal != settings.showOnExternalDisplays
                || oldStyle != settings.externalDisplayStyle
                || oldExpandedW != settings.expandedWidth
                || oldExpandedH != settings.expandedHeight
                || oldCompactW != settings.compactWingWidth
                || oldCompactH != settings.compactHeightAdjust
                || oldHUDStyle != settings.hudStyle

            if displayChanged {
                panelController.refreshLayout()
            }
            coordinator.fullscreenMonitor.evaluate()
            coordinator.syncAudioSpectrum()
            coordinator.syncHUDInterception()
            coordinator.onStateChanged?()
            pushStatusToSettingsHelper()

        case .previewExpanded:
            coordinator.previewExpandedFromSettings()

        case .previewCompact:
            coordinator.previewCompactFromSettings()

        case .testVolumeHUD:
            coordinator.handleHUDUpdate(
                HUDState(
                    kind: .volume,
                    value: hudMonitor.currentVolume,
                    isMuted: hudMonitor.isMuted
                )
            )

        case .testBrightnessHUD:
            coordinator.handleHUDUpdate(
                HUDState(
                    kind: .brightness,
                    value: hudMonitor.currentBrightness,
                    isMuted: false
                )
            )

        case .requestStatus:
            coordinator.syncHUDInterception()
            pushStatusToSettingsHelper()

        case .quit:
            NSApp.terminate(nil)
        }
    }
}
