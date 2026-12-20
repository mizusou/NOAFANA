import AppKit
import CoreGraphics
import SwiftUI

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class NotchHostingView<Content: View>: NSHostingView<Content> {
    var onScroll: ((CGFloat, Bool) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > 0.05 {
            onScroll?(event.scrollingDeltaY, event.hasPreciseScrollingDeltas)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

@MainActor
public final class NotchPanelController {
    private let coordinator: NotchCoordinator
    private var panels: [CGDirectDisplayID: ManagedPanel] = [:]
    private var screenObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var isCurrentlyHoveringAnyPanel = false

    private final class ManagedPanel {
        let panel: NotchPanel
        let metrics: ScreenNotchMetrics
        let displayID: CGDirectDisplayID
        var hideTask: Task<Void, Never>?
        var cachedHitRect: CGRect = .zero
        var isHidden: Bool = false

        init(panel: NotchPanel, metrics: ScreenNotchMetrics, displayID: CGDirectDisplayID) {
            self.panel = panel
            self.metrics = metrics
            self.displayID = displayID
        }
    }

    public init(coordinator: NotchCoordinator) {
        self.coordinator = coordinator
        coordinator.onStateChanged = { [weak self] in
            self?.updateAllPanels()
        }
    }

    public func start() {
        rebuildPanels()
        installMouseMonitors()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildPanels()
            }
        }
    }

    public func stop() {
        removeMouseMonitors()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        for managed in panels.values {
            managed.hideTask?.cancel()
            managed.panel.orderOut(nil)
            managed.panel.close()
        }
        panels.removeAll()
    }

    public func refreshLayout() {
        rebuildPanels()
    }

    private func installMouseMonitors() {
        removeMouseMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncMouseInteraction(at: NSEvent.mouseLocation)
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.syncMouseInteraction(at: NSEvent.mouseLocation)
            return event
        }
    }

    private func removeMouseMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func targetScreens() -> [NSScreen] {
        let allScreens = NSScreen.screens
        guard !allScreens.isEmpty else { return [] }

        if coordinator.settings.showOnExternalDisplays {
            return allScreens
        }

        if let builtIn = allScreens.first(where: \.isBuiltInDisplay) {
            return [builtIn]
        }

        return [NSScreen.main ?? allScreens[0]]
    }

    public func rebuildPanels() {
        let desiredScreens = targetScreens()
        let desiredIDs = Set(desiredScreens.compactMap(\.displayID))

        for (id, managed) in panels where !desiredIDs.contains(id) {
            managed.hideTask?.cancel()
            managed.panel.orderOut(nil)
            managed.panel.close()
            panels.removeValue(forKey: id)
        }

        for screen in desiredScreens {
            guard let displayID = screen.displayID else { continue }
            let metrics = ScreenNotchMetrics.from(screen: screen)
            let canvasFrame = NotchGeometryResult.fixedCanvasFrame(
                metrics: metrics,
                settings: coordinator.settings
            )

            if let existing = panels[displayID], existing.metrics == metrics {
                if existing.panel.frame != canvasFrame {
                    existing.panel.setFrame(canvasFrame, display: true)
                }
                updatePanelVisibility(existing, immediate: true)
                continue
            }

            if let existing = panels[displayID] {
                existing.hideTask?.cancel()
                existing.panel.orderOut(nil)
                existing.panel.close()
                panels.removeValue(forKey: displayID)
            }

            let managed = createPanel(metrics: metrics, displayID: displayID, canvasFrame: canvasFrame)
            panels[displayID] = managed
            updatePanelVisibility(managed, immediate: true)
            managed.panel.orderFrontRegardless()
        }

        syncMouseInteraction(at: NSEvent.mouseLocation)
    }

    public func updateAllPanels() {
        for managed in panels.values {
            updatePanelVisibility(managed, immediate: false)
        }
        syncMouseInteraction(at: NSEvent.mouseLocation)
    }

    private func createPanel(
        metrics: ScreenNotchMetrics,
        displayID: CGDirectDisplayID,
        canvasFrame: CGRect
    ) -> ManagedPanel {
        let panel = NotchPanel(
            contentRect: canvasFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]

        let rootView = NotchContainerView(
            coordinator: coordinator,
            metrics: metrics,
            displayID: displayID
        )
        let hostingView = NotchHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.onScroll = { [weak self] deltaY, isPrecise in
            self?.coordinator.handleScroll(deltaY: deltaY, isPrecise: isPrecise)
        }
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

        return ManagedPanel(panel: panel, metrics: metrics, displayID: displayID)
    }

    private func updatePanelVisibility(_ managed: ManagedPanel, immediate: Bool) {
        let state = coordinator.presentationState(for: managed.displayID)
        managed.hideTask?.cancel()

        if state == .hidden {
            managed.isHidden = true
            managed.cachedHitRect = .zero
            managed.panel.ignoresMouseEvents = true
            if immediate {
                managed.panel.alphaValue = 0
            } else {
                managed.hideTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(240))
                    guard !Task.isCancelled else { return }
                    managed.panel.alphaValue = 0
                }
            }
            return
        }

        let geom = NotchGeometry.compute(
            metrics: managed.metrics,
            state: state,
            settings: coordinator.settings,
            hasVisibleTrack: coordinator.hasVisibleTrack
        )
        managed.isHidden = false
        managed.cachedHitRect = geom.hitTestScreenRect(in: managed.metrics.screenFrame)
        managed.panel.alphaValue = 1
    }

    private func syncMouseInteraction(at mouseLocation: NSPoint) {
        var hoveringAny = false
        let forceAccept = coordinator.isInteractingWithSlider || coordinator.isDropTargeted

        for managed in panels.values {
            if managed.isHidden {
                if !managed.panel.ignoresMouseEvents {
                    managed.panel.ignoresMouseEvents = true
                }
                continue
            }

            let screenRect = managed.cachedHitRect
            let inside = mouseLocation.x >= screenRect.minX
                && mouseLocation.x <= screenRect.maxX
                && mouseLocation.y >= screenRect.minY
                && mouseLocation.y <= screenRect.maxY
            if inside {
                hoveringAny = true
            }

            let shouldAcceptEvents = inside || forceAccept
            if managed.panel.ignoresMouseEvents == shouldAcceptEvents {
                managed.panel.ignoresMouseEvents = !shouldAcceptEvents
            }
        }

        if hoveringAny != isCurrentlyHoveringAnyPanel {
            isCurrentlyHoveringAnyPanel = hoveringAny
            coordinator.handleHoverChanged(hoveringAny)
        }
    }
}
