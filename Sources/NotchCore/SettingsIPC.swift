import Foundation

public struct MainStatusSnapshot: Codable, Equatable, Sendable {
    public let isSystemHUDIntercepted: Bool
    public let hudTapMode: String?
    public let isAccessibilityGranted: Bool
    public let isInputMonitoringGranted: Bool
    public let audioSpectrumIsRunning: Bool
    public let audioSpectrumLastError: String?
    public let currentVolume: Double
    public let isMuted: Bool
    public let currentBrightness: Double

    public init(
        isSystemHUDIntercepted: Bool,
        hudTapMode: String?,
        isAccessibilityGranted: Bool,
        isInputMonitoringGranted: Bool,
        audioSpectrumIsRunning: Bool,
        audioSpectrumLastError: String?,
        currentVolume: Double,
        isMuted: Bool,
        currentBrightness: Double
    ) {
        self.isSystemHUDIntercepted = isSystemHUDIntercepted
        self.hudTapMode = hudTapMode
        self.isAccessibilityGranted = isAccessibilityGranted
        self.isInputMonitoringGranted = isInputMonitoringGranted
        self.audioSpectrumIsRunning = audioSpectrumIsRunning
        self.audioSpectrumLastError = audioSpectrumLastError
        self.currentVolume = currentVolume
        self.isMuted = isMuted
        self.currentBrightness = currentBrightness
    }
}

public struct SettingsToMainMessage: Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case sync
        case previewExpanded
        case previewCompact
        case testVolumeHUD
        case testBrightnessHUD
        case requestStatus
        case quit
    }

    public let kind: Kind
    public let configData: Data?

    public init(kind: Kind, configData: Data? = nil) {
        self.kind = kind
        self.configData = configData
    }
}

public struct MainToSettingsMessage: Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case status
        case focus
    }

    public let kind: Kind
    public let status: MainStatusSnapshot?

    public init(kind: Kind, status: MainStatusSnapshot? = nil) {
        self.kind = kind
        self.status = status
    }
}

public enum SettingsIPC {
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    public static func encodeLine<T: Encodable>(_ message: T) -> Data? {
        guard var data = try? encoder.encode(message) else { return nil }
        data.append(0x0A)
        return data
    }

    public static func decode<T: Decodable>(_ type: T.Type, from line: Data) -> T? {
        try? decoder.decode(type, from: line)
    }
}
