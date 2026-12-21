import Foundation
import Observation
import ServiceManagement
import SwiftUI

public enum ExpandTrigger: String, CaseIterable, Codable, Identifiable, Sendable {
    case hoverOrClick = "hoverOrClick"
    case clickOnly = "clickOnly"
    case hoverOnly = "hoverOnly"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .hoverOrClick: "Hover or Click"
        case .clickOnly: "Click Only"
        case .hoverOnly: "Hover Only"
        }
    }
}

public enum VisualizerStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case bars = "bars"
    case mirror = "mirror"
    case dots = "dots"
    case off = "off"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .bars: "iOS Bars"
        case .mirror: "Mirror Wave"
        case .dots: "Minimal Dots"
        case .off: "Off"
        }
    }
}

public enum VisualizerColorMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case artworkAccent = "artworkAccent"
    case monochrome = "monochrome"
    case custom = "custom"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .artworkAccent: "Artwork Accent"
        case .monochrome: "White / Monochrome"
        case .custom: "Custom Color"
        }
    }
}

public enum GradientColorMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case artworkAccent = "artworkAccent"
    case custom = "custom"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .artworkAccent: "Artwork Accent"
        case .custom: "Custom Color"
        }
    }
}

public enum ExternalDisplayStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case topNotch = "topNotch"
    case floatingPill = "floatingPill"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .topNotch: "Top Notch"
        case .floatingPill: "Floating Pill"
        }
    }
}

public enum ScrollAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case off = "off"
    case volume = "volume"
    case seek = "seek"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: "Off"
        case .volume: "Adjust Volume"
        case .seek: "Seek Track"
        }
    }
}

public enum HUDStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case wings = "wings"
    case expandedPill = "expandedPill"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .wings: "Compact Wings"
        case .expandedPill: "Drop-down Bar"
        }
    }
}

public enum IdleBehavior: String, CaseIterable, Codable, Identifiable, Sendable {
    case autoHide = "autoHide"
    case hoverZoneOnly = "hoverZoneOnly"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .autoHide: "Hide When Idle"
        case .hoverZoneOnly: "Hover Notch to Open"
        }
    }
}

@MainActor
@Observable
public final class SettingsStore {
    public enum Defaults {
        public static let compactWingWidth: Double = 38
        public static let compactHeightAdjust: Double = 0
        public static let expandedWidth: Double = 404
        public static let expandedHeight: Double = 190
        public static let expandedTopPadding: Double = 5
        public static let artworkCornerRadius: Double = 6
        public static let ambientGlowIntensity: Double = 0.0
        public static let accentGradientIntensity: Double = 50.0
        public static let visualizerBarCount: Int = 4
        public static let visualizerReactivity: Double = 1.0
        public static let hideWhenPausedDelay: Double = 8.0
        public static let hoverExpandDelay: Double = 0.12
        public static let hoverCollapseDelay: Double = 0.22
        public static let hudDuration: Double = 1.2
    }

    private let defaults: UserDefaults

    // MARK: - General
    public var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: Keys.launchAtLogin)
            if oldValue != launchAtLogin {
                syncLoginItem()
            }
        }
    }
    public var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: Keys.showMenuBarIcon) }
    }
    public var hideInFullscreen: Bool {
        didSet { defaults.set(hideInFullscreen, forKey: Keys.hideInFullscreen) }
    }
    public var idleBehavior: IdleBehavior {
        didSet { defaults.set(idleBehavior.rawValue, forKey: Keys.idleBehavior) }
    }
    public var enableShelf: Bool {
        didSet { defaults.set(enableShelf, forKey: Keys.enableShelf) }
    }

    // MARK: - Displays & Size
    public var showOnExternalDisplays: Bool {
        didSet { defaults.set(showOnExternalDisplays, forKey: Keys.showOnExternalDisplays) }
    }
    public var externalDisplayStyle: ExternalDisplayStyle {
        didSet { defaults.set(externalDisplayStyle.rawValue, forKey: Keys.externalDisplayStyle) }
    }
    public var compactWingWidth: Double {
        didSet { defaults.set(compactWingWidth, forKey: Keys.compactWingWidth) }
    }
    public var compactHeightAdjust: Double {
        didSet { defaults.set(compactHeightAdjust, forKey: Keys.compactHeightAdjust) }
    }
    public var expandedWidth: Double {
        didSet { defaults.set(expandedWidth, forKey: Keys.expandedWidth) }
    }
    public var expandedHeight: Double {
        didSet { defaults.set(expandedHeight, forKey: Keys.expandedHeight) }
    }
    public var expandedTopPadding: Double {
        didSet { defaults.set(expandedTopPadding, forKey: Keys.expandedTopPadding) }
    }
    public var artworkCornerRadius: Double {
        didSet { defaults.set(artworkCornerRadius, forKey: Keys.artworkCornerRadius) }
    }
    public var ambientGlowIntensity: Double {
        didSet { defaults.set(ambientGlowIntensity, forKey: Keys.ambientGlowIntensity) }
    }
    public var accentBackgroundGradient: Bool {
        didSet { defaults.set(accentBackgroundGradient, forKey: Keys.accentBackgroundGradient) }
    }
    public var gradientColorMode: GradientColorMode {
        didSet { defaults.set(gradientColorMode.rawValue, forKey: Keys.gradientColorMode) }
    }
    public var customGradientHex: String {
        didSet { defaults.set(customGradientHex, forKey: Keys.customGradientHex) }
    }
    public var accentGradientIntensity: Double {
        didSet { defaults.set(accentGradientIntensity, forKey: Keys.accentGradientIntensity) }
    }
    public var applyGradientToHUD: Bool {
        didSet { defaults.set(applyGradientToHUD, forKey: Keys.applyGradientToHUD) }
    }

    // MARK: - Now Playing & Visualizer
    public var enableNowPlaying: Bool {
        didSet { defaults.set(enableNowPlaying, forKey: Keys.enableNowPlaying) }
    }
    public var visualizerStyle: VisualizerStyle {
        didSet { defaults.set(visualizerStyle.rawValue, forKey: Keys.visualizerStyle) }
    }
    public var visualizerBarCount: Int {
        didSet { defaults.set(visualizerBarCount, forKey: Keys.visualizerBarCount) }
    }
    public var visualizerColorMode: VisualizerColorMode {
        didSet { defaults.set(visualizerColorMode.rawValue, forKey: Keys.visualizerColorMode) }
    }
    public var customVisualizerHex: String {
        didSet { defaults.set(customVisualizerHex, forKey: Keys.customVisualizerHex) }
    }
    public var reactiveVisualizer: Bool {
        didSet { defaults.set(reactiveVisualizer, forKey: Keys.reactiveVisualizer) }
    }
    public var visualizerReactivity: Double {
        didSet { defaults.set(visualizerReactivity, forKey: Keys.visualizerReactivity) }
    }
    public var showTrackChangePeek: Bool {
        didSet { defaults.set(showTrackChangePeek, forKey: Keys.showTrackChangePeek) }
    }
    public var hideWhenPausedDelay: Double {
        didSet { defaults.set(hideWhenPausedDelay, forKey: Keys.hideWhenPausedDelay) }
    }

    // MARK: - Interaction & Timing
    public var expandTrigger: ExpandTrigger {
        didSet { defaults.set(expandTrigger.rawValue, forKey: Keys.expandTrigger) }
    }
    public var hoverExpandDelay: Double {
        didSet { defaults.set(hoverExpandDelay, forKey: Keys.hoverExpandDelay) }
    }
    public var hoverCollapseDelay: Double {
        didSet { defaults.set(hoverCollapseDelay, forKey: Keys.hoverCollapseDelay) }
    }
    public var scrollAction: ScrollAction {
        didSet { defaults.set(scrollAction.rawValue, forKey: Keys.scrollAction) }
    }
    public var naturalScrollDirection: Bool {
        didSet { defaults.set(naturalScrollDirection, forKey: Keys.naturalScrollDirection) }
    }

    // MARK: - HUD (Volume & Brightness)
    public var enableVolumeHUD: Bool {
        didSet { defaults.set(enableVolumeHUD, forKey: Keys.enableVolumeHUD) }
    }
    public var enableBrightnessHUD: Bool {
        didSet { defaults.set(enableBrightnessHUD, forKey: Keys.enableBrightnessHUD) }
    }
    public var hudDuration: Double {
        didSet { defaults.set(hudDuration, forKey: Keys.hudDuration) }
    }
    public var hudStyle: HUDStyle {
        didSet { defaults.set(hudStyle.rawValue, forKey: Keys.hudStyle) }
    }
    public var hudShowPercentage: Bool {
        didSet { defaults.set(hudShowPercentage, forKey: Keys.hudShowPercentage) }
    }
    public var keepNowPlayingDuringHUD: Bool {
        didSet { defaults.set(keepNowPlayingDuringHUD, forKey: Keys.keepNowPlayingDuringHUD) }
    }
    public var replaceSystemHUD: Bool {
        didSet { defaults.set(replaceSystemHUD, forKey: Keys.replaceSystemHUD) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if defaults === UserDefaults.standard,
           defaults.object(forKey: Keys.migratedFromLegacy) == nil {
            for suiteName in ["com.tomas.yana", "com.tomas.notch"] {
                guard let legacy = UserDefaults(suiteName: suiteName) else { continue }
                let legacyDict = legacy.dictionaryRepresentation()
                for key in Keys.all where defaults.object(forKey: key) == nil {
                    if let val = legacyDict[key] {
                        defaults.set(val, forKey: key)
                    }
                }
            }
            defaults.set(true, forKey: Keys.migratedFromLegacy)
        }

        self.launchAtLogin = defaults.object(forKey: Keys.launchAtLogin) as? Bool ?? false
        self.showMenuBarIcon = defaults.object(forKey: Keys.showMenuBarIcon) as? Bool ?? true
        self.hideInFullscreen = defaults.object(forKey: Keys.hideInFullscreen) as? Bool ?? true
        self.idleBehavior = IdleBehavior(rawValue: defaults.string(forKey: Keys.idleBehavior) ?? "") ?? .hoverZoneOnly
        self.enableShelf = defaults.object(forKey: Keys.enableShelf) as? Bool ?? true

        self.showOnExternalDisplays = defaults.object(forKey: Keys.showOnExternalDisplays) as? Bool ?? false
        self.externalDisplayStyle = ExternalDisplayStyle(rawValue: defaults.string(forKey: Keys.externalDisplayStyle) ?? "") ?? .topNotch
        self.compactWingWidth = Self.clampedDouble(defaults.object(forKey: Keys.compactWingWidth) as? Double, default: Defaults.compactWingWidth, min: 26, max: 64)
        self.compactHeightAdjust = Self.clampedDouble(defaults.object(forKey: Keys.compactHeightAdjust) as? Double, default: Defaults.compactHeightAdjust, min: -4, max: 8)
        self.expandedWidth = Self.clampedDouble(defaults.object(forKey: Keys.expandedWidth) as? Double, default: Defaults.expandedWidth, min: 320, max: 480)
        self.expandedHeight = Self.clampedDouble(defaults.object(forKey: Keys.expandedHeight) as? Double, default: Defaults.expandedHeight, min: 164, max: 224)
        self.expandedTopPadding = Self.clampedDouble(defaults.object(forKey: Keys.expandedTopPadding) as? Double, default: Defaults.expandedTopPadding, min: 0, max: 24)
        self.artworkCornerRadius = Self.clampedDouble(defaults.object(forKey: Keys.artworkCornerRadius) as? Double, default: Defaults.artworkCornerRadius, min: 2, max: 12)
        self.ambientGlowIntensity = Self.clampedDouble(defaults.object(forKey: Keys.ambientGlowIntensity) as? Double, default: Defaults.ambientGlowIntensity, min: 0, max: 1.0)
        self.accentBackgroundGradient = defaults.object(forKey: Keys.accentBackgroundGradient) as? Bool ?? true
        self.gradientColorMode = GradientColorMode(rawValue: defaults.string(forKey: Keys.gradientColorMode) ?? "") ?? .artworkAccent
        self.customGradientHex = defaults.string(forKey: Keys.customGradientHex) ?? "#7AA2F7"
        self.accentGradientIntensity = Self.clampedDouble(defaults.object(forKey: Keys.accentGradientIntensity) as? Double, default: Defaults.accentGradientIntensity, min: 0, max: 100)
        self.applyGradientToHUD = defaults.object(forKey: Keys.applyGradientToHUD) as? Bool ?? true

        self.enableNowPlaying = defaults.object(forKey: Keys.enableNowPlaying) as? Bool ?? true
        self.visualizerStyle = VisualizerStyle(rawValue: defaults.string(forKey: Keys.visualizerStyle) ?? "") ?? .bars
        let savedBars = defaults.object(forKey: Keys.visualizerBarCount) as? Int ?? Defaults.visualizerBarCount
        self.visualizerBarCount = min(max(savedBars, 3), 7)
        self.visualizerColorMode = VisualizerColorMode(rawValue: defaults.string(forKey: Keys.visualizerColorMode) ?? "") ?? .artworkAccent
        self.customVisualizerHex = defaults.string(forKey: Keys.customVisualizerHex) ?? "#7AA2F7"
        self.reactiveVisualizer = defaults.object(forKey: Keys.reactiveVisualizer) as? Bool ?? false
        self.visualizerReactivity = Self.clampedDouble(defaults.object(forKey: Keys.visualizerReactivity) as? Double, default: Defaults.visualizerReactivity, min: 0.25, max: 2.5)
        self.showTrackChangePeek = defaults.object(forKey: Keys.showTrackChangePeek) as? Bool ?? true
        self.hideWhenPausedDelay = Self.clampedDouble(defaults.object(forKey: Keys.hideWhenPausedDelay) as? Double, default: Defaults.hideWhenPausedDelay, min: 0, max: 300)

        self.expandTrigger = ExpandTrigger(rawValue: defaults.string(forKey: Keys.expandTrigger) ?? "") ?? .hoverOrClick
        self.hoverExpandDelay = Self.clampedDouble(defaults.object(forKey: Keys.hoverExpandDelay) as? Double, default: Defaults.hoverExpandDelay, min: 0.04, max: 0.80)
        self.hoverCollapseDelay = Self.clampedDouble(defaults.object(forKey: Keys.hoverCollapseDelay) as? Double, default: Defaults.hoverCollapseDelay, min: 0.08, max: 1.00)
        self.scrollAction = ScrollAction(rawValue: defaults.string(forKey: Keys.scrollAction) ?? "") ?? .volume
        self.naturalScrollDirection = defaults.object(forKey: Keys.naturalScrollDirection) as? Bool ?? true

        self.enableVolumeHUD = defaults.object(forKey: Keys.enableVolumeHUD) as? Bool ?? true
        self.enableBrightnessHUD = defaults.object(forKey: Keys.enableBrightnessHUD) as? Bool ?? true
        self.hudDuration = Self.clampedDouble(defaults.object(forKey: Keys.hudDuration) as? Double, default: Defaults.hudDuration, min: 0.5, max: 3.5)
        self.hudStyle = HUDStyle(rawValue: defaults.string(forKey: Keys.hudStyle) ?? "") ?? .expandedPill
        self.hudShowPercentage = defaults.object(forKey: Keys.hudShowPercentage) as? Bool ?? true
        self.keepNowPlayingDuringHUD = defaults.object(forKey: Keys.keepNowPlayingDuringHUD) as? Bool ?? true
        self.replaceSystemHUD = defaults.object(forKey: Keys.replaceSystemHUD) as? Bool ?? true
    }

    public func resetToDefaults() {
        for key in Keys.all {
            defaults.removeObject(forKey: key)
        }
        launchAtLogin = false
        showMenuBarIcon = true
        hideInFullscreen = true
        idleBehavior = .hoverZoneOnly
        enableShelf = true

        showOnExternalDisplays = false
        externalDisplayStyle = .topNotch
        compactWingWidth = Defaults.compactWingWidth
        compactHeightAdjust = Defaults.compactHeightAdjust
        expandedWidth = Defaults.expandedWidth
        expandedHeight = Defaults.expandedHeight
        expandedTopPadding = Defaults.expandedTopPadding
        artworkCornerRadius = Defaults.artworkCornerRadius
        ambientGlowIntensity = Defaults.ambientGlowIntensity
        accentBackgroundGradient = true
        gradientColorMode = .artworkAccent
        customGradientHex = "#7AA2F7"
        accentGradientIntensity = Defaults.accentGradientIntensity
        applyGradientToHUD = true

        enableNowPlaying = true
        visualizerStyle = .bars
        visualizerBarCount = Defaults.visualizerBarCount
        visualizerColorMode = .artworkAccent
        customVisualizerHex = "#7AA2F7"
        reactiveVisualizer = false
        visualizerReactivity = Defaults.visualizerReactivity
        showTrackChangePeek = true
        hideWhenPausedDelay = Defaults.hideWhenPausedDelay

        expandTrigger = .hoverOrClick
        hoverExpandDelay = Defaults.hoverExpandDelay
        hoverCollapseDelay = Defaults.hoverCollapseDelay
        scrollAction = .volume
        naturalScrollDirection = true

        enableVolumeHUD = true
        enableBrightnessHUD = true
        hudDuration = Defaults.hudDuration
        hudStyle = .expandedPill
        hudShowPercentage = true
        keepNowPlayingDuringHUD = true
        replaceSystemHUD = true
    }

    public func resetSizesToDefaults() {
        compactWingWidth = Defaults.compactWingWidth
        compactHeightAdjust = Defaults.compactHeightAdjust
        expandedWidth = Defaults.expandedWidth
        expandedHeight = Defaults.expandedHeight
        expandedTopPadding = Defaults.expandedTopPadding
        artworkCornerRadius = Defaults.artworkCornerRadius
    }

    public enum ConfigError: LocalizedError {
        case invalidFormat

        public var errorDescription: String? {
            switch self {
            case .invalidFormat:
                return "Invalid NOAFANA config file."
            }
        }
    }

    /// Exports all settings as a pretty-printed JSON dictionary.
    public func exportConfigData() throws -> Data {
        let settingsDict: [String: Any] = [
            Keys.launchAtLogin: launchAtLogin,
            Keys.showMenuBarIcon: showMenuBarIcon,
            Keys.hideInFullscreen: hideInFullscreen,
            Keys.idleBehavior: idleBehavior.rawValue,
            Keys.enableShelf: enableShelf,
            Keys.showOnExternalDisplays: showOnExternalDisplays,
            Keys.externalDisplayStyle: externalDisplayStyle.rawValue,
            Keys.compactWingWidth: compactWingWidth,
            Keys.compactHeightAdjust: compactHeightAdjust,
            Keys.expandedWidth: expandedWidth,
            Keys.expandedHeight: expandedHeight,
            Keys.expandedTopPadding: expandedTopPadding,
            Keys.artworkCornerRadius: artworkCornerRadius,
            Keys.ambientGlowIntensity: ambientGlowIntensity,
            Keys.accentBackgroundGradient: accentBackgroundGradient,
            Keys.gradientColorMode: gradientColorMode.rawValue,
            Keys.customGradientHex: customGradientHex,
            Keys.accentGradientIntensity: accentGradientIntensity,
            Keys.applyGradientToHUD: applyGradientToHUD,
            Keys.enableNowPlaying: enableNowPlaying,
            Keys.visualizerStyle: visualizerStyle.rawValue,
            Keys.visualizerBarCount: visualizerBarCount,
            Keys.visualizerColorMode: visualizerColorMode.rawValue,
            Keys.customVisualizerHex: customVisualizerHex,
            Keys.reactiveVisualizer: reactiveVisualizer,
            Keys.visualizerReactivity: visualizerReactivity,
            Keys.showTrackChangePeek: showTrackChangePeek,
            Keys.hideWhenPausedDelay: hideWhenPausedDelay,
            Keys.expandTrigger: expandTrigger.rawValue,
            Keys.hoverExpandDelay: hoverExpandDelay,
            Keys.hoverCollapseDelay: hoverCollapseDelay,
            Keys.scrollAction: scrollAction.rawValue,
            Keys.naturalScrollDirection: naturalScrollDirection,
            Keys.enableVolumeHUD: enableVolumeHUD,
            Keys.enableBrightnessHUD: enableBrightnessHUD,
            Keys.hudDuration: hudDuration,
            Keys.hudStyle: hudStyle.rawValue,
            Keys.hudShowPercentage: hudShowPercentage,
            Keys.keepNowPlayingDuringHUD: keepNowPlayingDuringHUD,
            Keys.replaceSystemHUD: replaceSystemHUD
        ]
        let payload: [String: Any] = [
            "app": "NOAFANA",
            "version": 1,
            "settings": settingsDict
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }

    /// Imports settings from JSON (supports both wrapped `{ "settings": ... }` and flat key-value dicts).
    public func importConfigData(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ConfigError.invalidFormat
        }
        let dict = (root["settings"] as? [String: Any]) ?? root
        let allowedKeys = Set(Keys.all)
        var appliedAny = false
        for (key, value) in dict where allowedKeys.contains(key) {
            defaults.set(value, forKey: key)
            appliedAny = true
        }
        guard appliedAny else {
            throw ConfigError.invalidFormat
        }

        launchAtLogin = defaults.object(forKey: Keys.launchAtLogin) as? Bool ?? false
        showMenuBarIcon = defaults.object(forKey: Keys.showMenuBarIcon) as? Bool ?? true
        hideInFullscreen = defaults.object(forKey: Keys.hideInFullscreen) as? Bool ?? true
        idleBehavior = IdleBehavior(rawValue: defaults.string(forKey: Keys.idleBehavior) ?? "") ?? .hoverZoneOnly
        enableShelf = defaults.object(forKey: Keys.enableShelf) as? Bool ?? true

        showOnExternalDisplays = defaults.object(forKey: Keys.showOnExternalDisplays) as? Bool ?? false
        externalDisplayStyle = ExternalDisplayStyle(rawValue: defaults.string(forKey: Keys.externalDisplayStyle) ?? "") ?? .topNotch
        compactWingWidth = Self.clampedDouble(defaults.object(forKey: Keys.compactWingWidth) as? Double, default: Defaults.compactWingWidth, min: 26, max: 64)
        compactHeightAdjust = Self.clampedDouble(defaults.object(forKey: Keys.compactHeightAdjust) as? Double, default: Defaults.compactHeightAdjust, min: -4, max: 8)
        expandedWidth = Self.clampedDouble(defaults.object(forKey: Keys.expandedWidth) as? Double, default: Defaults.expandedWidth, min: 320, max: 480)
        expandedHeight = Self.clampedDouble(defaults.object(forKey: Keys.expandedHeight) as? Double, default: Defaults.expandedHeight, min: 164, max: 224)
        expandedTopPadding = Self.clampedDouble(defaults.object(forKey: Keys.expandedTopPadding) as? Double, default: Defaults.expandedTopPadding, min: 0, max: 24)
        artworkCornerRadius = Self.clampedDouble(defaults.object(forKey: Keys.artworkCornerRadius) as? Double, default: Defaults.artworkCornerRadius, min: 2, max: 12)
        ambientGlowIntensity = Self.clampedDouble(defaults.object(forKey: Keys.ambientGlowIntensity) as? Double, default: Defaults.ambientGlowIntensity, min: 0, max: 1.0)
        accentBackgroundGradient = defaults.object(forKey: Keys.accentBackgroundGradient) as? Bool ?? true
        gradientColorMode = GradientColorMode(rawValue: defaults.string(forKey: Keys.gradientColorMode) ?? "") ?? .artworkAccent
        customGradientHex = defaults.string(forKey: Keys.customGradientHex) ?? "#7AA2F7"
        accentGradientIntensity = Self.clampedDouble(defaults.object(forKey: Keys.accentGradientIntensity) as? Double, default: Defaults.accentGradientIntensity, min: 0, max: 100)
        applyGradientToHUD = defaults.object(forKey: Keys.applyGradientToHUD) as? Bool ?? true

        enableNowPlaying = defaults.object(forKey: Keys.enableNowPlaying) as? Bool ?? true
        visualizerStyle = VisualizerStyle(rawValue: defaults.string(forKey: Keys.visualizerStyle) ?? "") ?? .bars
        let savedBars = defaults.object(forKey: Keys.visualizerBarCount) as? Int ?? Defaults.visualizerBarCount
        visualizerBarCount = min(max(savedBars, 3), 7)
        visualizerColorMode = VisualizerColorMode(rawValue: defaults.string(forKey: Keys.visualizerColorMode) ?? "") ?? .artworkAccent
        customVisualizerHex = defaults.string(forKey: Keys.customVisualizerHex) ?? "#7AA2F7"
        reactiveVisualizer = defaults.object(forKey: Keys.reactiveVisualizer) as? Bool ?? false
        visualizerReactivity = Self.clampedDouble(defaults.object(forKey: Keys.visualizerReactivity) as? Double, default: Defaults.visualizerReactivity, min: 0.25, max: 2.5)
        showTrackChangePeek = defaults.object(forKey: Keys.showTrackChangePeek) as? Bool ?? true
        hideWhenPausedDelay = Self.clampedDouble(defaults.object(forKey: Keys.hideWhenPausedDelay) as? Double, default: Defaults.hideWhenPausedDelay, min: 0, max: 300)

        expandTrigger = ExpandTrigger(rawValue: defaults.string(forKey: Keys.expandTrigger) ?? "") ?? .hoverOrClick
        hoverExpandDelay = Self.clampedDouble(defaults.object(forKey: Keys.hoverExpandDelay) as? Double, default: Defaults.hoverExpandDelay, min: 0.04, max: 0.80)
        hoverCollapseDelay = Self.clampedDouble(defaults.object(forKey: Keys.hoverCollapseDelay) as? Double, default: Defaults.hoverCollapseDelay, min: 0.08, max: 1.00)
        scrollAction = ScrollAction(rawValue: defaults.string(forKey: Keys.scrollAction) ?? "") ?? .volume
        naturalScrollDirection = defaults.object(forKey: Keys.naturalScrollDirection) as? Bool ?? true

        enableVolumeHUD = defaults.object(forKey: Keys.enableVolumeHUD) as? Bool ?? true
        enableBrightnessHUD = defaults.object(forKey: Keys.enableBrightnessHUD) as? Bool ?? true
        hudDuration = Self.clampedDouble(defaults.object(forKey: Keys.hudDuration) as? Double, default: Defaults.hudDuration, min: 0.5, max: 3.5)
        hudStyle = HUDStyle(rawValue: defaults.string(forKey: Keys.hudStyle) ?? "") ?? .expandedPill
        hudShowPercentage = defaults.object(forKey: Keys.hudShowPercentage) as? Bool ?? true
        keepNowPlayingDuringHUD = defaults.object(forKey: Keys.keepNowPlayingDuringHUD) as? Bool ?? true
        replaceSystemHUD = defaults.object(forKey: Keys.replaceSystemHUD) as? Bool ?? true
    }

    private func syncLoginItem() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Non-fatal in ad-hoc / unsigned dev builds.
        }
    }

    private static func clampedDouble(_ value: Double?, default fallback: Double, min: Double, max: Double) -> Double {
        guard let value else { return fallback }
        return Swift.min(Swift.max(value, min), max)
    }

    private enum Keys {
        static let launchAtLogin = "notch.launchAtLogin"
        static let showMenuBarIcon = "notch.showMenuBarIcon"
        static let hideInFullscreen = "notch.hideInFullscreen"
        static let idleBehavior = "notch.idleBehavior"
        static let enableShelf = "notch.enableShelf"
        static let showOnExternalDisplays = "notch.showOnExternalDisplays"
        static let externalDisplayStyle = "notch.externalDisplayStyle"
        static let compactWingWidth = "notch.compactWingWidth"
        static let compactHeightAdjust = "notch.compactHeightAdjust"
        static let expandedWidth = "notch.expandedWidth"
        static let expandedHeight = "notch.expandedHeight"
        static let expandedTopPadding = "notch.expandedTopPadding"
        static let artworkCornerRadius = "notch.artworkCornerRadius"
        static let ambientGlowIntensity = "notch.ambientGlowIntensity"
        static let accentBackgroundGradient = "notch.accentBackgroundGradient"
        static let gradientColorMode = "notch.gradientColorMode"
        static let customGradientHex = "notch.customGradientHex"
        static let accentGradientIntensity = "notch.accentGradientIntensity"
        static let applyGradientToHUD = "notch.applyGradientToHUD"
        static let enableNowPlaying = "notch.enableNowPlaying"
        static let visualizerStyle = "notch.visualizerStyle"
        static let visualizerBarCount = "notch.visualizerBarCount"
        static let visualizerColorMode = "notch.visualizerColorMode"
        static let customVisualizerHex = "notch.customVisualizerHex"
        static let reactiveVisualizer = "notch.reactiveVisualizer"
        static let visualizerReactivity = "notch.visualizerReactivity"
        static let showTrackChangePeek = "notch.showTrackChangePeek"
        static let hideWhenPausedDelay = "notch.hideWhenPausedDelay"
        static let expandTrigger = "notch.expandTrigger"
        static let hoverExpandDelay = "notch.hoverExpandDelay"
        static let hoverCollapseDelay = "notch.hoverCollapseDelay"
        static let scrollAction = "notch.scrollAction"
        static let naturalScrollDirection = "notch.naturalScrollDirection"
        static let enableVolumeHUD = "notch.enableVolumeHUD"
        static let enableBrightnessHUD = "notch.enableBrightnessHUD"
        static let hudDuration = "notch.hudDuration"
        static let hudStyle = "notch.hudStyle"
        static let hudShowPercentage = "notch.hudShowPercentage"
        static let keepNowPlayingDuringHUD = "notch.keepNowPlayingDuringHUD"
        static let replaceSystemHUD = "notch.replaceSystemHUD"
        static let migratedFromLegacy = "noafana.migratedFromLegacy"

        static let all = [
            launchAtLogin, showMenuBarIcon, hideInFullscreen, idleBehavior, enableShelf,
            showOnExternalDisplays, externalDisplayStyle, compactWingWidth, compactHeightAdjust,
            expandedWidth, expandedHeight, expandedTopPadding, artworkCornerRadius, ambientGlowIntensity, accentBackgroundGradient,
            gradientColorMode, customGradientHex, accentGradientIntensity, applyGradientToHUD,
            enableNowPlaying, visualizerStyle, visualizerBarCount, visualizerColorMode,
            customVisualizerHex, reactiveVisualizer, visualizerReactivity, showTrackChangePeek, hideWhenPausedDelay,
            expandTrigger, hoverExpandDelay, hoverCollapseDelay, scrollAction, naturalScrollDirection,
            enableVolumeHUD, enableBrightnessHUD, hudDuration, hudStyle, hudShowPercentage,
            keepNowPlayingDuringHUD, replaceSystemHUD
        ]
    }
}
