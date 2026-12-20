import AppKit
import CoreGraphics
import Foundation

public struct ScreenNotchMetrics: Equatable, Sendable {
    public let screenFrame: CGRect
    public let hasHardwareNotch: Bool
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat

    public init(
        screenFrame: CGRect,
        hasHardwareNotch: Bool,
        notchWidth: CGFloat,
        notchHeight: CGFloat
    ) {
        self.screenFrame = screenFrame
        self.hasHardwareNotch = hasHardwareNotch
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
    }

    @MainActor
    public static func from(screen: NSScreen) -> ScreenNotchMetrics {
        let frame = screen.frame
        let topInset = screen.safeAreaInsets.top

        if topInset > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let computedWidth = max(120, right.minX - left.maxX)
            return ScreenNotchMetrics(
                screenFrame: frame,
                hasHardwareNotch: true,
                notchWidth: computedWidth,
                notchHeight: topInset
            )
        }

        // Notchless display (external monitor or older Mac)
        let menuBarHeight = max(24, frame.maxY - screen.visibleFrame.maxY)
        return ScreenNotchMetrics(
            screenFrame: frame,
            hasHardwareNotch: false,
            notchWidth: 0,
            notchHeight: min(menuBarHeight, 34)
        )
    }
}

public enum NotchPresentationState: Equatable, Sendable {
    case hidden
    case idleHoverTarget
    case compactNowPlaying
    case peekNowPlaying
    case hud
    case expanded
}

public struct NotchGeometryResult: Equatable, Sendable {
    public let contentWidth: CGFloat
    public let contentHeight: CGFloat
    public let topEarRadius: CGFloat
    public let bottomCornerRadius: CGFloat
    public let isFloatingPill: Bool
    public let topOffset: CGFloat

    public var totalPanelWidth: CGFloat {
        contentWidth + (isFloatingPill ? 24 : topEarRadius * 2 + 12)
    }

    public var totalPanelHeight: CGFloat {
        contentHeight + topOffset + 18
    }

    public func panelFrame(in screenFrame: CGRect) -> CGRect {
        let w = ceil(totalPanelWidth)
        let h = ceil(totalPanelHeight)
        let x = round(screenFrame.midX - w / 2.0)
        let y = round(screenFrame.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    public func hitTestScreenRect(in screenFrame: CGRect) -> CGRect {
        let topPad: CGFloat = topOffset == 0 ? 4 : 0
        return CGRect(
            x: screenFrame.midX - contentWidth / 2.0,
            y: screenFrame.maxY - topOffset - contentHeight,
            width: contentWidth,
            height: contentHeight + topPad
        )
    }

    @MainActor
    public static func fixedCanvasFrame(
        metrics: ScreenNotchMetrics,
        settings: SettingsStore
    ) -> CGRect {
        let expanded = NotchGeometry.compute(metrics: metrics, state: .expanded, settings: settings)
        let peek = NotchGeometry.compute(metrics: metrics, state: .peekNowPlaying, settings: settings)
        let hud = NotchGeometry.compute(metrics: metrics, state: .hud, settings: settings)
        let w = ceil(max(expanded.totalPanelWidth, peek.totalPanelWidth, hud.totalPanelWidth) + 140)
        let h = ceil(max(expanded.totalPanelHeight, peek.totalPanelHeight, hud.totalPanelHeight) + 90)
        let x = round(metrics.screenFrame.midX - w / 2.0)
        let y = round(metrics.screenFrame.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

public enum NotchGeometry {
    @MainActor
    public static func compute(
        metrics: ScreenNotchMetrics,
        state: NotchPresentationState,
        settings: SettingsStore,
        hasVisibleTrack: Bool = false
    ) -> NotchGeometryResult {
        compute(
            metrics: metrics,
            state: state,
            compactWingWidth: settings.compactWingWidth,
            compactHeightAdjust: settings.compactHeightAdjust,
            expandedWidth: settings.expandedWidth,
            expandedHeight: settings.expandedHeight,
            externalDisplayStyle: settings.externalDisplayStyle,
            hudStyle: settings.hudStyle,
            keepNowPlayingDuringHUD: settings.keepNowPlayingDuringHUD,
            hasVisibleTrack: hasVisibleTrack
        )
    }

    public static func compute(
        metrics: ScreenNotchMetrics,
        state: NotchPresentationState,
        compactWingWidth: Double,
        compactHeightAdjust: Double,
        expandedWidth: Double,
        expandedHeight: Double,
        externalDisplayStyle: ExternalDisplayStyle,
        hudStyle: HUDStyle,
        keepNowPlayingDuringHUD: Bool = false,
        hasVisibleTrack: Bool = false
    ) -> NotchGeometryResult {
        let isFloating = !metrics.hasHardwareNotch && externalDisplayStyle == .floatingPill
        let topOffset: CGFloat = isFloating ? 8 : 0
        let baseHeight = max(26, metrics.notchHeight + CGFloat(compactHeightAdjust))
        let earRadius: CGFloat = isFloating ? 0 : 8

        switch state {
        case .hidden:
            return NotchGeometryResult(
                contentWidth: max(metrics.notchWidth, 1),
                contentHeight: 1,
                topEarRadius: 0,
                bottomCornerRadius: 1,
                isFloatingPill: isFloating,
                topOffset: topOffset
            )

        case .idleHoverTarget:
            let width = metrics.hasHardwareNotch ? metrics.notchWidth : 150
            return NotchGeometryResult(
                contentWidth: width,
                contentHeight: metrics.hasHardwareNotch ? metrics.notchHeight : 24,
                topEarRadius: isFloating ? 0 : 6,
                bottomCornerRadius: isFloating ? 12 : 10,
                isFloatingPill: isFloating,
                topOffset: topOffset
            )

        case .compactNowPlaying:
            let wing = CGFloat(compactWingWidth) + earRadius
            let centerWidth = metrics.hasHardwareNotch ? metrics.notchWidth : 104
            let width = centerWidth + wing * 2
            return NotchGeometryResult(
                contentWidth: width,
                contentHeight: baseHeight,
                topEarRadius: isFloating ? 0 : earRadius,
                bottomCornerRadius: isFloating ? baseHeight / 2 : 12,
                isFloatingPill: isFloating,
                topOffset: topOffset
            )

        case .peekNowPlaying:
            let wing = max(CGFloat(compactWingWidth) + 128, 166) + earRadius
            let centerWidth = metrics.hasHardwareNotch ? metrics.notchWidth : 64
            return NotchGeometryResult(
                contentWidth: centerWidth + wing * 2,
                contentHeight: baseHeight,
                topEarRadius: isFloating ? 0 : earRadius,
                bottomCornerRadius: isFloating ? baseHeight / 2 : 12,
                isFloatingPill: isFloating,
                topOffset: topOffset
            )

        case .hud:
            switch hudStyle {
            case .wings:
                let wing = min(max(CGFloat(compactWingWidth), 36), 44) + earRadius
                let centerWidth = metrics.hasHardwareNotch ? metrics.notchWidth : 72
                return NotchGeometryResult(
                    contentWidth: centerWidth + wing * 2,
                    contentHeight: baseHeight,
                    topEarRadius: isFloating ? 0 : earRadius,
                    bottomCornerRadius: isFloating ? baseHeight / 2 : 12,
                    isFloatingPill: isFloating,
                    topOffset: topOffset
                )
            case .expandedPill:
                if keepNowPlayingDuringHUD && hasVisibleTrack {
                    let wing = CGFloat(compactWingWidth) + earRadius
                    let centerWidth = metrics.hasHardwareNotch ? metrics.notchWidth : 104
                    let width = max(centerWidth + wing * 2, 260)
                    let height = baseHeight + 32
                    return NotchGeometryResult(
                        contentWidth: width,
                        contentHeight: height,
                        topEarRadius: isFloating ? 0 : earRadius,
                        bottomCornerRadius: isFloating ? 20 : 16,
                        isFloatingPill: isFloating,
                        topOffset: topOffset
                    )
                }
                let width = metrics.hasHardwareNotch ? (metrics.notchWidth + earRadius * 2) : 220
                let height = baseHeight + 30
                return NotchGeometryResult(
                    contentWidth: width,
                    contentHeight: height,
                    topEarRadius: isFloating ? 0 : earRadius,
                    bottomCornerRadius: isFloating ? 20 : 16,
                    isFloatingPill: isFloating,
                    topOffset: topOffset
                )
            }

        case .expanded:
            let minWidth = metrics.hasHardwareNotch ? metrics.notchWidth + 110 : 320
            let width = max(CGFloat(expandedWidth), minWidth)
            let height = max(CGFloat(expandedHeight), metrics.notchHeight + 128)
            return NotchGeometryResult(
                contentWidth: width,
                contentHeight: height,
                topEarRadius: isFloating ? 0 : 12,
                bottomCornerRadius: isFloating ? 26 : 24,
                isFloatingPill: isFloating,
                topOffset: topOffset
            )
        }
    }
}
