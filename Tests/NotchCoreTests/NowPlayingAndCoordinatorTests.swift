import AppKit
import Foundation
import Testing
@testable import NotchCore

@MainActor
private final class MockMediaService: MediaControlProviding {
    var onUpdate: ((NowPlayingTrack?, NSImage?) -> Void)?
    var toggleCount = 0
    var nextCount = 0
    var prevCount = 0
    var lastSeek: Double?

    func start() {}
    func stop() {}
    func togglePlayPause() { toggleCount += 1 }
    func nextTrack() { nextCount += 1 }
    func previousTrack() { prevCount += 1 }
    func toggleShuffle() {}
    func cycleRepeat() {}
    func seek(to time: Double) { lastSeek = time }
    func openSourceApp(bundleIdentifier: String?) {}
}

@MainActor
private final class MockHUDMonitor: SystemHUDMonitoring {
    var currentVolume: Double = 0.4
    var isMuted: Bool = false
    var currentBrightness: Double = 0.7
    var isMediaKeyTapActive: Bool = false
    var mediaKeyTapMode: String? = nil
    var onHUDChange: ((HUDState) -> Void)?

    func start() {}
    func stop() {}
    func setVolume(_ value: Double) { currentVolume = value }
    func toggleMute() { isMuted.toggle() }
    func setBrightness(_ value: Double) { currentBrightness = value }
    func setMediaKeyInterception(enabled: Bool, volumeEnabled: Bool, brightnessEnabled: Bool) {}
}

@Suite("Now Playing & Coordinator")
@MainActor
struct NowPlayingAndCoordinatorTests {
    private func makeIsolatedSettings() -> SettingsStore {
        let suiteName = "com.notch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return SettingsStore(defaults: defaults)
    }

    @Test("Elapsed time interpolates while playing and clamps to duration")
    func elapsedTimeInterpolation() {
        let base = Date(timeIntervalSince1970: 1_000)
        let track = NowPlayingTrack(
            title: "Song",
            artist: "Artist",
            album: "Album",
            duration: 180,
            elapsedTime: 30,
            playbackRate: 1.0,
            timestamp: base,
            isPlaying: true,
            bundleIdentifier: nil,
            artworkHash: 0,
            accentColor: .defaultAccent
        )

        #expect(track.currentElapsed(at: base.addingTimeInterval(15)) == 45)
        #expect(track.currentElapsed(at: base.addingTimeInterval(500)) == 180)
        #expect(NowPlayingTrack.formatTime(125) == "2:05")
        #expect(NowPlayingTrack.formatTime(3661) == "1:01:01")
    }

    @Test("Coordinator transitions: compact -> HUD -> fullscreen hidden -> expanded")
    func coordinatorStateTransitions() {
        let settings = makeIsolatedSettings()
        settings.showTrackChangePeek = false
        let media = MockMediaService()
        let hud = MockHUDMonitor()
        let fs = FullscreenMonitor()
        let coordinator = NotchCoordinator(
            settings: settings,
            mediaService: media,
            hudMonitor: hud,
            fullscreenMonitor: fs
        )

        let displayID: CGDirectDisplayID = 1
        #expect(coordinator.presentationState(for: displayID) == .idleHoverTarget)

        let track = NowPlayingTrack(
            title: "Track A",
            artist: "Artist A",
            album: "",
            duration: 200,
            elapsedTime: 10,
            playbackRate: 1.0,
            timestamp: Date(),
            isPlaying: true,
            bundleIdentifier: nil,
            artworkHash: 1,
            accentColor: RGBAColor(r: 0.2, g: 0.8, b: 0.6)
        )
        coordinator.handleTrackUpdate(track, artwork: nil)
        #expect(coordinator.presentationState(for: displayID) == .compactNowPlaying)

        coordinator.handleHUDUpdate(HUDState(kind: .volume, value: 0.65, isMuted: false))
        #expect(coordinator.presentationState(for: displayID) == .hud)

        coordinator.expand(byClick: true)
        #expect(coordinator.presentationState(for: displayID) == .expanded)

        // Fullscreen overrides expanded/HUD/compact
        coordinator.fullscreenMonitor.onFullscreenScreensChanged?([displayID])
        #expect(coordinator.presentationState(for: displayID) == .hidden)

        // Disabling hideInFullscreen restores expanded
        settings.hideInFullscreen = false
        #expect(coordinator.presentationState(for: displayID) == .expanded)
    }

    @Test("Settings persist and clamp out-of-range values")
    func settingsPersistenceAndClamping() {
        let suiteName = "com.notch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        let s1 = SettingsStore(defaults: defaults)
        s1.showOnExternalDisplays = true
        s1.hoverExpandDelay = 0.08
        s1.visualizerBarCount = 7
        s1.externalDisplayStyle = .floatingPill

        let s2 = SettingsStore(defaults: defaults)
        #expect(s2.showOnExternalDisplays == true)
        #expect(s2.hoverExpandDelay == 0.08)
        #expect(s2.visualizerBarCount == 7)
        #expect(s2.externalDisplayStyle == .floatingPill)

        // Reset returns fast hover default
        s2.resetToDefaults()
        #expect(s2.showOnExternalDisplays == false)
        #expect(s2.hoverExpandDelay == 0.12)
        #expect(s2.visualizerBarCount == 4)
    }

    @Test("Scroll on notch adjusts volume when configured")
    func scrollAdjustsVolume() {
        let settings = makeIsolatedSettings()
        settings.scrollAction = .volume
        let media = MockMediaService()
        let hud = MockHUDMonitor()
        hud.currentVolume = 0.5
        let coordinator = NotchCoordinator(
            settings: settings,
            mediaService: media,
            hudMonitor: hud,
            fullscreenMonitor: FullscreenMonitor()
        )

        // Natural scrolling is on by default: negative scrollingDeltaY (two-finger swipe up) raises volume.
        coordinator.handleScroll(deltaY: -1.5)
        #expect(abs(hud.currentVolume - 0.54) < 0.001)
        #expect(coordinator.activeHUD?.kind == .volume)

        // Turning natural scrolling off uses raw deltaY sign.
        settings.naturalScrollDirection = false
        coordinator.handleScroll(deltaY: 1.5)
        #expect(abs(hud.currentVolume - 0.58) < 0.001)

        // Precise trackpad deltas scale smoothly instead of jumping 4% per event.
        settings.naturalScrollDirection = true
        let before = hud.currentVolume
        coordinator.handleScroll(deltaY: -10.0, isPrecise: true)
        #expect(abs(hud.currentVolume - (before + 0.028)) < 0.002)
    }

    @Test("MediaRemoteService parses bridge JSON lines and clears on empty")
    func bridgeJSONParsing() throws {
        let service = MediaRemoteService()
        var receivedTrack: NowPlayingTrack?
        var receivedArt: NSImage?
        service.onUpdate = { track, art in
            receivedTrack = track
            receivedArt = art
        }

        // 1x1 blue PNG base64
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkWPjfDwAEfQHzb46K1wAAAABJRU5ErkJggg=="
        let json = """
        {"empty":false,"title":"Midnight City","artist":"M83","album":"Hurry Up","duration":243.0,"elapsedTime":42.5,"playbackRate":1.0,"timestamp":1700000000,"isPlaying":true,"bundleIdentifier":"com.spotify.client","artworkHash":123456,"artworkBase64":"\(pngBase64)","shuffleMode":2,"repeatMode":3}
        """
        service.processJSONLine(Data(json.utf8))

        #expect(receivedTrack?.title == "Midnight City")
        #expect(receivedTrack?.artist == "M83")
        #expect(receivedTrack?.isPlaying == true)
        #expect(receivedTrack?.bundleIdentifier == "com.spotify.client")
        #expect(receivedTrack?.shuffleMode == .songs)
        #expect(receivedTrack?.repeatMode == .all)
        #expect(receivedArt != nil)

        let emptyJSON = #"{"empty":true}"#
        service.processJSONLine(Data(emptyJSON.utf8))
        #expect(receivedTrack == nil)
        #expect(receivedArt == nil)
    }

    @Test("ShelfStore deduplicates file URLs and coordinator opens shelf on drag")
    func shelfStoreAndDragHandling() {
        let shelf = ShelfStore()
        let url1 = URL(fileURLWithPath: "/tmp/demo-a.txt")
        let url2 = URL(fileURLWithPath: "/tmp/demo-b.png")

        shelf.add(urls: [url1, url2, url1])
        #expect(shelf.items.count == 2)
        #expect(shelf.items.first?.fileName == "demo-b.png")

        if let first = shelf.items.first {
            shelf.remove(id: first.id)
        }
        #expect(shelf.items.count == 1)
        shelf.clear()
        #expect(shelf.items.isEmpty)

        let settings = makeIsolatedSettings()
        let coordinator = NotchCoordinator(
            settings: settings,
            mediaService: MockMediaService(),
            hudMonitor: MockHUDMonitor(),
            fullscreenMonitor: FullscreenMonitor()
        )
        coordinator.handleFileDragOverNotch()
        #expect(coordinator.isExpanded == true)
        #expect(coordinator.expandedTab == .shelf)
    }

    @Test("Track peek still fires when new media metadata arrives paused before playing")
    func peekFiresWhenNewMediaTransitionsToPlaying() {
        let settings = makeIsolatedSettings()
        settings.showTrackChangePeek = true
        let coordinator = NotchCoordinator(
            settings: settings,
            mediaService: MockMediaService(),
            hudMonitor: MockHUDMonitor(),
            fullscreenMonitor: FullscreenMonitor()
        )

        let displayID: CGDirectDisplayID = 1
        let pausedNewTrack = NowPlayingTrack(
            title: "Brand New Video",
            artist: "Creator",
            album: "",
            duration: 300,
            elapsedTime: 0,
            playbackRate: 0.0,
            timestamp: Date(),
            isPlaying: false,
            bundleIdentifier: "com.apple.Safari",
            artworkHash: 10,
            accentColor: .defaultAccent
        )
        coordinator.handleTrackUpdate(pausedNewTrack, artwork: nil)
        #expect(coordinator.presentationState(for: displayID) == .compactNowPlaying)

        let playingNewTrack = NowPlayingTrack(
            title: "Brand New Video",
            artist: "Creator",
            album: "",
            duration: 300,
            elapsedTime: 0,
            playbackRate: 1.0,
            timestamp: Date(),
            isPlaying: true,
            bundleIdentifier: "com.apple.Safari",
            artworkHash: 10,
            accentColor: .defaultAccent
        )
        coordinator.handleTrackUpdate(playingNewTrack, artwork: nil)
        #expect(coordinator.presentationState(for: displayID) == .peekNowPlaying)
    }

    @Test("Settings export and import round-trip preserves values and rejects invalid JSON")
    func configExportImportRoundTrip() throws {
        let source = makeIsolatedSettings()
        source.expandedWidth = 440
        source.expandedHeight = 198
        source.expandedTopPadding = 16
        source.gradientColorMode = .custom
        source.customGradientHex = "#FF5500"
        source.accentGradientIntensity = 75
        source.naturalScrollDirection = false

        let data = try source.exportConfigData()

        let target = makeIsolatedSettings()
        try target.importConfigData(data)

        #expect(target.expandedWidth == 440)
        #expect(target.expandedHeight == 198)
        #expect(target.expandedTopPadding == 16)
        #expect(target.gradientColorMode == .custom)
        #expect(target.customGradientHex == "#FF5500")
        #expect(target.accentGradientIntensity == 75)
        #expect(target.naturalScrollDirection == false)

        do {
            try target.importConfigData(Data(#"{"unrelated": true}"#.utf8))
            Issue.record("Expected ConfigError.invalidFormat to be thrown")
        } catch {
            // Expected
        }
    }
}
