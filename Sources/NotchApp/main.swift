import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import NotchCore

if CommandLine.arguments.contains("--probe") {
    @MainActor
    func runProbe() {
        print("Bundle ID:", Bundle.main.bundleIdentifier ?? "nil")
        print("AXIsProcessTrusted:", AXIsProcessTrusted(), "ListenAccess:", CGPreflightListenEventAccess())
        let hidTap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: CGEventMask(1 << 14), callback: { _, _, e, _ in Unmanaged.passUnretained(e) }, userInfo: nil)
        let sessTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: CGEventMask(1 << 14), callback: { _, _, e, _ in Unmanaged.passUnretained(e) }, userInfo: nil)
        print("hidTap:", hidTap != nil, "sessTap:", sessTap != nil)
        for screen in NSScreen.screens {
            let m = ScreenNotchMetrics.from(screen: screen)
            print("Screen:", screen.localizedName, "hasNotch:", m.hasHardwareNotch, "notchSize:", m.notchWidth, "x", m.notchHeight)
        }
        let hud = SystemHUDMonitor()
        hud.start()
        hud.setMediaKeyInterception(enabled: true, volumeEnabled: true, brightnessEnabled: true)
        print("Volume:", hud.currentVolume, "Muted:", hud.isMuted, "Brightness:", hud.currentBrightness)
        print("MediaKeyTapActive:", hud.isMediaKeyTapActive, "Mode:", hud.mediaKeyTapMode ?? "none")

        let media = MediaRemoteService()
        media.onUpdate = { track, artwork in
            if let track {
                print("NowPlaying:", track.title, "-", track.artist, "playing:", track.isPlaying, "hasArt:", artwork != nil)
            } else {
                print("NowPlaying: none")
            }
        }
        media.start()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            hud.stop()
            media.stop()
            exit(0)
        }
    }
    _ = NSApplication.shared
    MainActor.assumeIsolated { runProbe() }
    RunLoop.main.run()
} else if CommandLine.arguments.contains("--settings") {
    let app = NSApplication.shared
    let delegate = SettingsHelperAppDelegate()
    app.delegate = delegate
    app.run()
} else {
    let app = NSApplication.shared
    let delegate = NotchAppDelegate()
    app.delegate = delegate
    app.run()
}
