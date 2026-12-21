import AppKit
import Foundation
import NotchCore
import Observation
import SwiftUI

/// Separate short-lived helper process (`Noafana --settings`).
/// Keeps SwiftUI's Form/CoreUI/malloc caches completely out of the main notch process.
@MainActor
public final class SettingsHelperAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var settings: SettingsStore!
    private var coordinator: NotchCoordinator!
    private var window: NSWindow?
    private var observeTask: Task<Void, Never>?
    private var sendDebounceTask: Task<Void, Never>?
    private var stdinBuffer = Data()
    private var isQuitting = false

    private static let newlineByte = Data([0x0A])

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        settings = SettingsStore()
        coordinator = NotchCoordinator(
            settings: settings,
            mediaService: MediaRemoteService(),
            hudMonitor: SystemHUDMonitor(),
            fullscreenMonitor: FullscreenMonitor()
        )
        coordinator.isSettingsHelperProxy = true
        coordinator.onProxyAction = { [weak self] message in
            guard let self else { return }
            if message.kind != .sync && message.kind != .requestStatus && message.kind != .quit {
                self.sendDebounceTask?.cancel()
                self.sendDebounceTask = nil
                self.sendSyncNow()
            }
            self.send(message)
        }

        let view = SettingsView(
            settings: settings,
            coordinator: coordinator,
            onDisplaySettingsChanged: { [weak self] in
                self?.scheduleSync()
            },
            onQuit: { [weak self] in
                self?.send(SettingsToMainMessage(kind: .quit))
                self?.terminateHelper()
            }
        )

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 548),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "NOAFANA Settings"
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.autorecalculatesKeyViewLoop = false
        win.isReleasedWhenClosed = false
        win.setContentSize(NSSize(width: 660, height: 548))
        win.center()
        win.delegate = self
        win.contentView = NSHostingView(rootView: view)

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(nil)

        listenToMainProcess()
        observeAllSettings()
        send(SettingsToMainMessage(kind: .requestStatus))
    }

    public func applicationWillTerminate(_ notification: Notification) {
        observeTask?.cancel()
        sendDebounceTask?.cancel()
        FileHandle.standardInput.readabilityHandler = nil
    }

    public func windowWillClose(_ notification: Notification) {
        terminateHelper()
    }

    private func terminateHelper() {
        guard !isQuitting else { return }
        isQuitting = true
        flushPendingSync()
        NSApp.terminate(nil)
    }

    private func flushPendingSync() {
        if sendDebounceTask != nil {
            sendDebounceTask?.cancel()
            sendDebounceTask = nil
            sendSyncNow()
        }
    }

    private func observeAllSettings() {
        observeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = try? self.settings.exportConfigData()
                    } onChange: {
                        continuation.resume()
                    }
                }
                guard !Task.isCancelled else { return }
                self.scheduleSync()
            }
        }
    }

    private func scheduleSync() {
        sendDebounceTask?.cancel()
        sendDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard let self, !Task.isCancelled else { return }
            self.sendDebounceTask = nil
            self.sendSyncNow()
        }
    }

    private func sendSyncNow() {
        guard let data = try? settings.exportConfigData() else { return }
        send(SettingsToMainMessage(kind: .sync, configData: data))
    }

    private func send(_ message: SettingsToMainMessage) {
        guard let line = SettingsIPC.encodeLine(message) else { return }
        try? FileHandle.standardOutput.write(contentsOf: line)
    }

    private func listenToMainProcess() {
        let stdinHandle = FileHandle.standardInput
        stdinHandle.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                // Main process closed the pipe / exited — shut down helper cleanly.
                handle.readabilityHandler = nil
                Task { @MainActor [weak self] in
                    self?.terminateHelper()
                }
                return
            }
            Task { @MainActor [weak self] in
                self?.consumeStdinChunk(chunk)
            }
        }
    }

    private func consumeStdinChunk(_ chunk: Data) {
        stdinBuffer.append(chunk)
        while let range = stdinBuffer.range(of: Self.newlineByte) {
            let line = stdinBuffer.subdata(in: 0..<range.lowerBound)
            stdinBuffer.removeSubrange(0..<range.upperBound)
            guard !line.isEmpty,
                  let message = SettingsIPC.decode(MainToSettingsMessage.self, from: line) else {
                continue
            }
            switch message.kind {
            case .status:
                if let snapshot = message.status {
                    coordinator.applyRemoteStatus(snapshot)
                }
            case .focus:
                NSApp.activate(ignoringOtherApps: true)
                window?.makeKeyAndOrderFront(nil)
            }
        }
    }
}
