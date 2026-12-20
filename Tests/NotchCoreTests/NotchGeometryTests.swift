import CoreGraphics
import Foundation
import Testing
@testable import NotchCore

@Suite("Notch Geometry")
struct NotchGeometryTests {
    private let notchedMetrics = ScreenNotchMetrics(
        screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
        hasHardwareNotch: true,
        notchWidth: 220,
        notchHeight: 38
    )

    private let externalMetrics = ScreenNotchMetrics(
        screenFrame: CGRect(x: 1800, y: 0, width: 2560, height: 1440),
        hasHardwareNotch: false,
        notchWidth: 0,
        notchHeight: 28
    )

    @Test("Compact notch spans physical notch plus symmetric wings")
    func compactNotchedGeometry() {
        let geom = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .compactNowPlaying,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 158,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings
        )

        #expect(geom.contentWidth == 312.0)
        #expect(geom.contentHeight == 38.0)
        #expect(geom.isFloatingPill == false)
        #expect(geom.topOffset == 0.0)
        #expect(geom.topEarRadius == 8.0)

        let panelFrame = geom.panelFrame(in: notchedMetrics.screenFrame)
        #expect(panelFrame.midX == 900.0)
        #expect(panelFrame.maxY == 1169.0)
    }

    @Test("External display floating pill offsets from top and sets capsule ears")
    func externalFloatingPillGeometry() {
        let geom = NotchGeometry.compute(
            metrics: externalMetrics,
            state: .compactNowPlaying,
            compactWingWidth: 40,
            compactHeightAdjust: 2,
            expandedWidth: 380,
            expandedHeight: 158,
            externalDisplayStyle: .floatingPill,
            hudStyle: .wings
        )

        #expect(geom.isFloatingPill == true)
        #expect(geom.topEarRadius == 0)
        #expect(geom.topOffset == 8)
        #expect(geom.contentHeight == 30)
        #expect(geom.bottomCornerRadius == 15)
    }

    @Test("Expanded state clamps to safe minimum above physical notch")
    func expandedMinimumWidth() {
        let geom = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .expanded,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 260, // intentionally too narrow
            expandedHeight: 100, // intentionally too short
            externalDisplayStyle: .topNotch,
            hudStyle: .wings
        )

        #expect(geom.contentWidth >= 220 + 110)
        #expect(geom.contentHeight >= 38 + 96)
    }

    @Test("NotchShape generates non-empty closed path for both notched and pill modes")
    func notchShapePaths() {
        let rect = CGRect(x: 0, y: 0, width: 312, height: 38)
        let notchedPath = NotchShape(topEarRadius: 8, bottomCornerRadius: 12, isFloatingPill: false).path(in: rect)
        let pillPath = NotchShape(topEarRadius: 0, bottomCornerRadius: 19, isFloatingPill: true).path(in: rect)

        #expect(!notchedPath.isEmpty)
        #expect(!pillPath.isEmpty)
        #expect(notchedPath.boundingRect.width <= rect.width + 0.1)
        #expect(pillPath.boundingRect.height <= rect.height + 0.1)
    }

    @Test("Fixed canvas frame stays centered and bounds expanded state")
    @MainActor
    func fixedCanvasBounds() {
        let settings = SettingsStore(defaults: UserDefaults(suiteName: "com.notch.tests.canvas.\(UUID().uuidString)")!)
        let canvas = NotchGeometryResult.fixedCanvasFrame(metrics: notchedMetrics, settings: settings)
        let expanded = NotchGeometry.compute(metrics: notchedMetrics, state: .expanded, settings: settings)

        #expect(canvas.midX == notchedMetrics.screenFrame.midX)
        #expect(canvas.maxY == notchedMetrics.screenFrame.maxY)
        #expect(canvas.width >= expanded.totalPanelWidth)
        #expect(canvas.height >= expanded.totalPanelHeight)
    }

    @Test("HUD preserves compact Now Playing width when keepNowPlayingDuringHUD is enabled")
    func hudKeepsNowPlayingWidth() {
        let compact = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .compactNowPlaying,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 176,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings
        )
        let hud = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .hud,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 176,
            externalDisplayStyle: .topNotch,
            hudStyle: .expandedPill,
            keepNowPlayingDuringHUD: true,
            hasVisibleTrack: true
        )

        #expect(hud.contentWidth == compact.contentWidth)
        #expect(hud.topEarRadius == compact.topEarRadius)
        #expect(hud.contentHeight == compact.contentHeight + 32.0)
    }

    @Test("Wings HUD stays flush with notch height even when media is playing")
    func wingsHUDAlwaysFlush() {
        let compact = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .compactNowPlaying,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 176,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings
        )
        let wingsHUD = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .hud,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 176,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings,
            keepNowPlayingDuringHUD: true,
            hasVisibleTrack: true
        )

        #expect(wingsHUD.contentHeight == compact.contentHeight)
        #expect(wingsHUD.topEarRadius == compact.topEarRadius)
    }

    @Test("Hit test screen rect includes the exact top edge of the screen")
    func topEdgeHitTest() {
        let compact = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .compactNowPlaying,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 176,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings
        )
        let rect = compact.hitTestScreenRect(in: notchedMetrics.screenFrame)
        let topEdgePoint = CGPoint(x: notchedMetrics.screenFrame.midX, y: notchedMetrics.screenFrame.maxY)
        let belowNotchPoint = CGPoint(x: notchedMetrics.screenFrame.midX, y: rect.minY - 1)

        #expect(topEdgePoint.x >= rect.minX && topEdgePoint.x <= rect.maxX)
        #expect(topEdgePoint.y >= rect.minY && topEdgePoint.y <= rect.maxY)
        #expect(belowNotchPoint.y < rect.minY)
    }

    @Test("Track change peek stays flush with notch height and expands horizontally")
    func peekExpandsHorizontallyWithoutVerticalOverlap() {
        let compact = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .compactNowPlaying,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 176,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings
        )
        let peek = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .peekNowPlaying,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 176,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings
        )

        #expect(peek.contentHeight == compact.contentHeight)
        #expect(peek.contentWidth >= compact.contentWidth + 200.0)
    }

    @Test("Idle HUD wings stay compact when nothing is playing")
    func idleHUDStaysCompact() {
        let compact = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .compactNowPlaying,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 170,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings
        )
        let idleHUD = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .hud,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 170,
            externalDisplayStyle: .topNotch,
            hudStyle: .wings,
            keepNowPlayingDuringHUD: true,
            hasVisibleTrack: false
        )

        #expect(idleHUD.contentHeight == compact.contentHeight)
        #expect(idleHUD.contentWidth <= compact.contentWidth)
    }

    @Test("Idle drop-down HUD drops straight down matching physical notch width")
    func idleExpandedPillDropsStraightDown() {
        let idlePill = NotchGeometry.compute(
            metrics: notchedMetrics,
            state: .hud,
            compactWingWidth: 38,
            compactHeightAdjust: 0,
            expandedWidth: 380,
            expandedHeight: 170,
            externalDisplayStyle: .topNotch,
            hudStyle: .expandedPill,
            keepNowPlayingDuringHUD: true,
            hasVisibleTrack: false
        )

        #expect(idlePill.contentWidth - idlePill.topEarRadius * 2 == notchedMetrics.notchWidth)
        #expect(idlePill.contentHeight == notchedMetrics.notchHeight + 30.0)
    }
}
