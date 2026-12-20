import AppKit
import Foundation

public enum ShuffleMode: Int, Equatable, Sendable {
    case unknown = 0
    case off = 1
    case songs = 2
    case albums = 3

    public var isActive: Bool {
        self == .songs || self == .albums
    }
}

public enum RepeatMode: Int, Equatable, Sendable {
    case unknown = 0
    case off = 1
    case one = 2
    case all = 3

    public var isActive: Bool {
        self == .one || self == .all
    }
}

public struct NowPlayingTrack: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let duration: Double
    public let elapsedTime: Double
    public let playbackRate: Double
    public let timestamp: Date
    public let isPlaying: Bool
    public let bundleIdentifier: String?
    public let artworkHash: Int
    public let accentColor: RGBAColor
    public let shuffleMode: ShuffleMode
    public let repeatMode: RepeatMode

    public init(
        title: String,
        artist: String,
        album: String,
        duration: Double,
        elapsedTime: Double,
        playbackRate: Double,
        timestamp: Date,
        isPlaying: Bool,
        bundleIdentifier: String?,
        artworkHash: Int,
        accentColor: RGBAColor,
        shuffleMode: ShuffleMode = .unknown,
        repeatMode: RepeatMode = .unknown
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.elapsedTime = elapsedTime
        self.playbackRate = playbackRate
        self.timestamp = timestamp
        self.isPlaying = isPlaying
        self.bundleIdentifier = bundleIdentifier
        self.artworkHash = artworkHash
        self.accentColor = accentColor
        self.shuffleMode = shuffleMode
        self.repeatMode = repeatMode
    }

    public var isEmpty: Bool {
        title.isEmpty && artist.isEmpty
    }

    public var identityKey: String {
        "\(title)|\(artist)|\(album)|\(Int(duration.rounded()))"
    }

    public func currentElapsed(at date: Date = Date()) -> Double {
        guard duration > 0 else { return max(0, elapsedTime) }
        guard isPlaying, playbackRate > 0 else {
            return min(max(0, elapsedTime), duration)
        }
        let delta = max(0, date.timeIntervalSince(timestamp)) * playbackRate
        return min(max(0, elapsedTime + delta), duration)
    }

    public static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}
