import AppKit
import CoreGraphics
import Foundation
import Observation

public enum ExpandedTab: String, Equatable, Sendable {
    case player
    case shelf
}

@MainActor
@Observable
public final class NotchCoordinator {
    public let settings: SettingsStore
    public let mediaService: MediaControlProviding
    public let hudMonitor: SystemHUDMonitoring
    public let fullscreenMonitor: FullscreenMonitor
    public let shelf = ShelfStore()
    public let audioSpectrum = AudioSpectrumMonitor()

    public private(set) var currentTrack: NowPlayingTrack?
    public private(set) var currentArtwork: NSImage?
    public private(set) var activeHUD: HUDState?
    public private(set) var isExpanded: Bool = false
    public private(set) var isSystemHUDIntercepted: Bool = false
    public private(set) var hudTapMode: String?
    public private(set) var isAccessibilityGranted: Bool = false
    public private(set) var isInputMonitoringGranted: Bool = false
    public var expandedTab: ExpandedTab = .player
    public var isDropTargeted: Bool = false {
        didSet {
            if !isDropTargeted && !isHovering {
                scheduleCollapseIfNeeded()
            }
        }
    }
    public private(set) var isHovering: Bool = false
    public private(set) var isPeeking: Bool = false
    public private(set) var isPausedTimedOut: Bool = false
    public private(set) var fullscreenDisplayIDs: Set<CGDirectDisplayID> = []

    public var isInteractingWithSlider: Bool = false {
        didSet {
            if !isInteractingWithSlider && !isHovering {
                scheduleCollapseIfNeeded()
            }
        }
    }

    public var onOpenSettings: (() -> Void)?
    public var onQuit: (() -> Void)?
    public var onStateChanged: (() -> Void)?
    public var isSettingsHelperProxy: Bool = false
    public var onProxyAction: ((SettingsToMainMessage) -> Void)?

    private var hoverExpandTask: Task<Void, Never>?
    private var hoverCollapseTask: Task<Void, Never>?
    private var hudDismissTask: Task<Void, Never>?
    private var peekDismissTask: Task<Void, Never>?
    private var pauseHideTask: Task<Void, Never>?

    private var lastTrackIdentity: String?
    private var lastPeekedTrackIdentity: String?
    private var wasOpenedByClick: Bool = false
    private var outsideClickMonitor: Any?
    private var sleepObservers: [NSObjectProtocol] = []
    private var isDisplayAsleep: Bool = false
    private var scrollVolumeAccumulator: Double = 0
    private var lastScrollVolumeTime: Date = .distantPast
    private var lastAppliedScrollVolume: Double = -1

    public init(
        settings: SettingsStore,
        mediaService: MediaControlProviding,
        hudMonitor: SystemHUDMonitoring,
        fullscreenMonitor: FullscreenMonitor
    ) {
        self.settings = settings
        self.mediaService = mediaService
        self.hudMonitor = hudMonitor
        self.fullscreenMonitor = fullscreenMonitor

        wireCallbacks()
    }

    public func start() {
        installSleepObservers()
        mediaService.start()
        hudMonitor.start()
        syncHUDInterception()
        syncAudioSpectrum()
        fullscreenMonitor.start()
    }

    private var isAnyTargetDisplayVisible: Bool {
        guard !isDisplayAsleep else { return false }
        guard settings.hideInFullscreen else { return true }
        let allScreens = NSScreen.screens
        guard !allScreens.isEmpty else { return true }
        let targets: [NSScreen]
        if settings.showOnExternalDisplays {
            targets = allScreens
        } else if let builtIn = allScreens.first(where: \.isBuiltInDisplay) {
            targets = [builtIn]
        } else {
            targets = [NSScreen.main ?? allScreens[0]]
        }
        return targets.contains { screen in
            guard let id = screen.displayID else { return true }
            return !fullscreenDisplayIDs.contains(id)
        }
    }

    public func syncAudioSpectrum() {
        guard !isSettingsHelperProxy else { return }
        let shouldRun = settings.reactiveVisualizer
            && settings.enableNowPlaying
            && settings.visualizerStyle != .off
            && (currentTrack?.isPlaying == true)
            && isAnyTargetDisplayVisible
        audioSpectrum.setActive(shouldRun)
    }

    public func syncHUDInterception() {
        if isSettingsHelperProxy {
            isAccessibilityGranted = SystemHUDMonitor.isAccessibilityGranted
            isInputMonitoringGranted = SystemHUDMonitor.isInputMonitoringGranted
            onProxyAction?(SettingsToMainMessage(kind: .requestStatus))
            return
        }
        isAccessibilityGranted = SystemHUDMonitor.isAccessibilityGranted
        isInputMonitoringGranted = SystemHUDMonitor.isInputMonitoringGranted
        hudMonitor.setMediaKeyInterception(
            enabled: settings.replaceSystemHUD,
            volumeEnabled: settings.enableVolumeHUD,
            brightnessEnabled: settings.enableBrightnessHUD
        )
        isSystemHUDIntercepted = hudMonitor.isMediaKeyTapActive
        hudTapMode = hudMonitor.mediaKeyTapMode
    }

    public func statusSnapshot() -> MainStatusSnapshot {
        MainStatusSnapshot(
            isSystemHUDIntercepted: isSystemHUDIntercepted,
            hudTapMode: hudTapMode,
            isAccessibilityGranted: isAccessibilityGranted,
            isInputMonitoringGranted: isInputMonitoringGranted,
            audioSpectrumIsRunning: audioSpectrum.isRunning,
            audioSpectrumLastError: audioSpectrum.lastError,
            currentVolume: hudMonitor.currentVolume,
            isMuted: hudMonitor.isMuted,
            currentBrightness: hudMonitor.currentBrightness
        )
    }

    public func applyRemoteStatus(_ snapshot: MainStatusSnapshot) {
        isSystemHUDIntercepted = snapshot.isSystemHUDIntercepted
        hudTapMode = snapshot.hudTapMode
        isAccessibilityGranted = snapshot.isAccessibilityGranted
        isInputMonitoringGranted = snapshot.isInputMonitoringGranted
        audioSpectrum.applyRemoteStatus(
            isRunning: snapshot.audioSpectrumIsRunning,
            lastError: snapshot.audioSpectrumLastError
        )
    }

    public func stop() {
        cancelAllTasks()
        removeOutsideClickMonitor()
        removeSleepObservers()
        audioSpectrum.stop()
        mediaService.stop()
        hudMonitor.stop()
        fullscreenMonitor.stop()
    }

    private func installSleepObservers() {
        removeSleepObservers()
        let ws = NSWorkspace.shared.notificationCenter
        let sleepToken = ws.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isDisplayAsleep = true
                self?.syncAudioSpectrum()
            }
        }
        let wakeToken = ws.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isDisplayAsleep = false
                self?.syncAudioSpectrum()
            }
        }
        sleepObservers = [sleepToken, wakeToken]
    }

    private func removeSleepObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        for token in sleepObservers {
            ws.removeObserver(token)
        }
        sleepObservers.removeAll()
    }

    private func wireCallbacks() {
        mediaService.onUpdate = { [weak self] track, artwork in
            self?.handleTrackUpdate(track, artwork: artwork)
        }

        hudMonitor.onHUDChange = { [weak self] hud in
            self?.handleHUDUpdate(hud)
        }

        fullscreenMonitor.onFullscreenScreensChanged = { [weak self] ids in
            self?.fullscreenDisplayIDs = ids
            self?.syncAudioSpectrum()
            self?.onStateChanged?()
        }
    }

    public var hasVisibleTrack: Bool {
        guard settings.enableNowPlaying,
              let track = currentTrack,
              !track.isEmpty else {
            return false
        }
        return !isPausedTimedOut || isExpanded
    }

    public var activeVisualizerColor: RGBAColor {
        switch settings.visualizerColorMode {
        case .artworkAccent:
            return currentTrack?.accentColor ?? .defaultAccent
        case .monochrome:
            return RGBAColor(r: 0.94, g: 0.95, b: 0.98)
        case .custom:
            return ColorExtractor.color(fromHex: settings.customVisualizerHex)
        }
    }

    public func presentationState(for displayID: CGDirectDisplayID?) -> NotchPresentationState {
        if settings.hideInFullscreen, let displayID, fullscreenDisplayIDs.contains(displayID) {
            return .hidden
        }

        if isExpanded {
            return .expanded
        }

        if activeHUD != nil {
            return .hud
        }

        if isPeeking && hasVisibleTrack {
            return .peekNowPlaying
        }

        if hasVisibleTrack {
            return .compactNowPlaying
        }

        if settings.idleBehavior == .hoverZoneOnly {
            return .idleHoverTarget
        }

        return .hidden
    }

    // MARK: - Media & HUD Updates

    public func handleTrackUpdate(_ track: NowPlayingTrack?, artwork: NSImage?) {
        let oldIdentity = lastTrackIdentity
        let newIdentity = track?.identityKey
        let wasHiddenDueToPause = isPausedTimedOut

        currentTrack = track
        currentArtwork = artwork

        guard let track, !track.isEmpty else {
            lastTrackIdentity = nil
            lastPeekedTrackIdentity = nil
            isPausedTimedOut = false
            pauseHideTask?.cancel()
            peekDismissTask?.cancel()
            isPeeking = false
            syncAudioSpectrum()
            onStateChanged?()
            return
        }

        if track.isPlaying {
            isPausedTimedOut = false
            pauseHideTask?.cancel()
        } else {
            schedulePauseHideIfNeeded()
        }

        syncAudioSpectrum()

        if newIdentity != oldIdentity {
            lastTrackIdentity = newIdentity
            if isExpanded {
                lastPeekedTrackIdentity = newIdentity
            }
        }

        let shouldPeekForNewTrack = newIdentity != lastPeekedTrackIdentity
        let shouldPeekForResumeAfterHide = wasHiddenDueToPause && track.isPlaying
        if settings.showTrackChangePeek && settings.enableNowPlaying && track.isPlaying && !isExpanded {
            if shouldPeekForNewTrack || shouldPeekForResumeAfterHide {
                lastPeekedTrackIdentity = newIdentity
                triggerTrackPeek()
            }
        }

        onStateChanged?()
    }

    public func handleHUDUpdate(_ hud: HUDState) {
        if isSettingsHelperProxy {
            let kind: SettingsToMainMessage.Kind = hud.kind == .brightness ? .testBrightnessHUD : .testVolumeHUD
            onProxyAction?(SettingsToMainMessage(kind: kind))
            return
        }
        switch hud.kind {
        case .volume where !settings.enableVolumeHUD:
            return
        case .brightness where !settings.enableBrightnessHUD:
            return
        default:
            break
        }

        activeHUD = hud
        hudDismissTask?.cancel()
        let duration = settings.hudDuration
        hudDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.activeHUD = nil
            self?.onStateChanged?()
        }
        onStateChanged?()
    }

    private func triggerTrackPeek() {
        isPeeking = true
        peekDismissTask?.cancel()
        peekDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.isPeeking = false
            self?.onStateChanged?()
        }
    }

    private func schedulePauseHideIfNeeded() {
        pauseHideTask?.cancel()
        let delay = settings.hideWhenPausedDelay
        guard delay > 0 else {
            isPausedTimedOut = false
            return
        }

        pauseHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            if self.currentTrack?.isPlaying == false {
                self.isPausedTimedOut = true
                self.isPeeking = false
                self.onStateChanged?()
            }
        }
    }

    // MARK: - Pointer & Click Interaction

    public func handleHoverChanged(_ hovering: Bool) {
        isHovering = hovering

        if hovering {
            hoverCollapseTask?.cancel()
            guard settings.expandTrigger != .clickOnly else { return }
            guard !isExpanded else { return }

            hoverExpandTask?.cancel()
            let delay = settings.hoverExpandDelay
            hoverExpandTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.isHovering else { return }
                self.expand(byClick: false)
            }
        } else {
            hoverExpandTask?.cancel()
            scheduleCollapseIfNeeded()
        }
    }

    public func handleNotchClick() {
        guard settings.expandTrigger != .hoverOnly else { return }
        if isExpanded {
            collapse()
        } else {
            expand(byClick: true)
        }
    }

    public func handleScroll(deltaY: CGFloat, isPrecise: Bool = false) {
        guard abs(deltaY) > (isPrecise ? 0.05 : 0.2) else { return }
        // On macOS with Natural Scrolling enabled, swiping fingers UP sends negative scrollingDeltaY.
        let signedDelta = settings.naturalScrollDirection ? -deltaY : deltaY

        switch settings.scrollAction {
        case .off:
            return
        case .volume:
            if isPrecise {
                let now = Date()
                // Reset the base accumulator after a pause so external volume changes are respected.
                if now.timeIntervalSince(lastScrollVolumeTime) > 0.45 {
                    scrollVolumeAccumulator = hudMonitor.currentVolume
                    lastAppliedScrollVolume = hudMonitor.currentVolume
                }
                lastScrollVolumeTime = now

                let delta = Double(signedDelta) * 0.0028
                scrollVolumeAccumulator = min(max(scrollVolumeAccumulator + delta, 0), 1)
                let next = scrollVolumeAccumulator
                guard abs(next - lastAppliedScrollVolume) >= 0.004 || next == 0 || next == 1 else {
                    return
                }
                lastAppliedScrollVolume = next
                hudMonitor.setVolume(next)
                if settings.enableVolumeHUD {
                    handleHUDUpdate(HUDState(kind: .volume, value: next, isMuted: next <= 0.001))
                }
            } else {
                let step = Double(signedDelta > 0 ? 0.04 : -0.04)
                let next = min(max(hudMonitor.currentVolume + step, 0), 1)
                hudMonitor.setVolume(next)
                if settings.enableVolumeHUD {
                    handleHUDUpdate(HUDState(kind: .volume, value: next, isMuted: next <= 0.001))
                }
            }
        case .seek:
            guard let track = currentTrack, track.duration > 0 else { return }
            let step: Double = isPrecise
                ? Double(signedDelta) * 0.22
                : Double(signedDelta > 0 ? 5.0 : -5.0)
            let next = min(max(track.currentElapsed() + step, 0), track.duration)
            mediaService.seek(to: next)
        }
    }

    public func expand(byClick: Bool, tab: ExpandedTab? = nil) {
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        isPeeking = false
        wasOpenedByClick = byClick
        if let tab {
            expandedTab = tab
        } else if !settings.enableShelf {
            expandedTab = .player
        }
        isExpanded = true

        if byClick || settings.expandTrigger == .clickOnly {
            installOutsideClickMonitor()
        }
        onStateChanged?()
    }

    public func handleFileDragOverNotch() {
        guard settings.enableShelf else { return }
        if !isExpanded || expandedTab != .shelf {
            expand(byClick: false, tab: .shelf)
        }
    }

    public func previewExpandedFromSettings() {
        if isSettingsHelperProxy {
            onProxyAction?(SettingsToMainMessage(kind: .previewExpanded))
            return
        }
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        isPeeking = false
        wasOpenedByClick = true
        if !isExpanded {
            isExpanded = true
        }
        installOutsideClickMonitor()
        onStateChanged?()
    }

    public func previewCompactFromSettings() {
        if isSettingsHelperProxy {
            onProxyAction?(SettingsToMainMessage(kind: .previewCompact))
            return
        }
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        if isExpanded {
            collapse()
        }
    }

    public func collapse() {
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        wasOpenedByClick = false
        isExpanded = false
        removeOutsideClickMonitor()
        onStateChanged?()
    }

    private func scheduleCollapseIfNeeded() {
        hoverCollapseTask?.cancel()
        guard isExpanded else { return }
        guard !isInteractingWithSlider else { return }

        if settings.expandTrigger == .clickOnly && wasOpenedByClick {
            return
        }

        let delay = settings.hoverCollapseDelay
        hoverCollapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            guard !self.isHovering, !self.isInteractingWithSlider, !self.isDropTargeted else { return }
            self.collapse()
        }
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isExpanded, !self.isHovering else { return }
                self.collapse()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    private func cancelAllTasks() {
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        hudDismissTask?.cancel()
        peekDismissTask?.cancel()
        pauseHideTask?.cancel()
    }

    // MARK: - Media Actions

    public func togglePlayPause() {
        mediaService.togglePlayPause()
    }

    public func nextTrack() {
        mediaService.nextTrack()
    }

    public func previousTrack() {
        mediaService.previousTrack()
    }

    public func toggleShuffle() {
        mediaService.toggleShuffle()
    }

    public func cycleRepeat() {
        mediaService.cycleRepeat()
    }

    public func seek(to time: Double) {
        mediaService.seek(to: time)
    }

    public func openPlayingApp() {
        mediaService.openSourceApp(bundleIdentifier: currentTrack?.bundleIdentifier)
    }
}
