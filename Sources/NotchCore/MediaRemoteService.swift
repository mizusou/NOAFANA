import AppKit
import Foundation

@MainActor
public protocol MediaControlProviding: AnyObject {
    var onUpdate: ((NowPlayingTrack?, NSImage?) -> Void)? { get set }
    func start()
    func stop()
    func togglePlayPause()
    func nextTrack()
    func previousTrack()
    func toggleShuffle()
    func cycleRepeat()
    func seek(to time: Double)
    func openSourceApp(bundleIdentifier: String?)
}

public struct BridgePayload: Decodable, Sendable {
    public let empty: Bool?
    public let title: String?
    public let artist: String?
    public let album: String?
    public let duration: Double?
    public let elapsedTime: Double?
    public let playbackRate: Double?
    public let timestamp: Double?
    public let isPlaying: Bool?
    public let bundleIdentifier: String?
    public let artworkHash: Int?
    public let artworkBase64: String?
    public let shuffleMode: Int?
    public let repeatMode: Int?
}

@MainActor
public final class MediaRemoteService: MediaControlProviding {
    public var onUpdate: ((NowPlayingTrack?, NSImage?) -> Void)?

    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stdoutBuffer = Data()
    private var isStarted = false

    private static let newlineByte = Data([0x0A])
    private var cachedArtworkHash: Int = 0
    private var cachedArtwork: NSImage?
    private var cachedAccent: RGBAColor = .defaultAccent

    public init() {}

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        launchBridgeProcess()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false

        if let proc = process {
            proc.terminationHandler = nil
            sendCommand("quit")
            stdoutPipe?.fileHandleForReading.readabilityHandler = nil
            if proc.isRunning {
                proc.terminate()
            }
        }
        process = nil
        stdinPipe = nil
        stdoutPipe = nil
        stdoutBuffer.removeAll(keepingCapacity: false)
        cachedArtworkHash = 0
        cachedArtwork = nil
        cachedAccent = .defaultAccent
    }

    public func togglePlayPause() {
        sendCommand("toggle")
    }

    public func nextTrack() {
        sendCommand("next")
    }

    public func previousTrack() {
        sendCommand("prev")
    }

    public func toggleShuffle() {
        sendCommand("shuffle")
    }

    public func cycleRepeat() {
        sendCommand("repeat")
    }

    public func seek(to time: Double) {
        sendCommand(String(format: "seek:%.3f", max(0, time)))
    }

    public func openSourceApp(bundleIdentifier: String?) {
        guard let bundleIdentifier,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func sendCommand(_ command: String) {
        guard let handle = stdinPipe?.fileHandleForWriting,
              let data = (command + "\n").data(using: .utf8) else { return }
        try? handle.write(contentsOf: data)
    }

    private func launchBridgeProcess() {
        guard let dylibPath = resolveBridgeDylibPath() else {
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // Apple-signed /usr/bin/perl loads our MediaRemote bridge dylib so mediaremoted authorizes Now Playing.
        let perlScript = """
        use DynaLoader;
        my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $sym = DynaLoader::dl_find_symbol($lib, "notch_media_bridge_run") or die "missing symbol";
        DynaLoader::dl_install_xsub("main::notch_media_bridge_run", $sym);
        notch_media_bridge_run();
        """
        proc.arguments = ["-e", perlScript, dylibPath]

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor [weak self] in
                self?.consumeStdoutChunk(chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isStarted else { return }
                // Auto-restart once if terminated unexpectedly
                self.process = nil
                self.stdinPipe = nil
                self.stdoutPipe = nil
                try? await Task.sleep(for: .seconds(1.5))
                if self.isStarted {
                    self.launchBridgeProcess()
                }
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.stdinPipe = inPipe
            self.stdoutPipe = outPipe
        } catch {
            proc.terminate()
        }
    }

    private func resolveBridgeDylibPath() -> String? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let frameworks = Bundle.main.privateFrameworksURL {
            candidates.append(frameworks.appendingPathComponent("libNotchMediaBridge.dylib"))
        }
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(execDir.appendingPathComponent("libNotchMediaBridge.dylib"))
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent(".build/release/libNotchMediaBridge.dylib"))
        candidates.append(cwd.appendingPathComponent(".build/debug/libNotchMediaBridge.dylib"))

        return candidates.first { fm.fileExists(atPath: $0.path) }?.path
    }

    private func consumeStdoutChunk(_ chunk: Data) {
        stdoutBuffer.append(chunk)
        while let range = stdoutBuffer.range(of: Self.newlineByte) {
            let lineData = stdoutBuffer.subdata(in: 0..<range.lowerBound)
            stdoutBuffer.removeSubrange(0..<range.upperBound)
            if !lineData.isEmpty {
                processJSONLine(lineData)
            }
        }
    }

    public func processJSONLine(_ lineData: Data) {
        guard let payload = try? JSONDecoder().decode(BridgePayload.self, from: lineData) else {
            return
        }

        if payload.empty == true {
            cachedArtworkHash = 0
            cachedArtwork = nil
            cachedAccent = .defaultAccent
            onUpdate?(nil, nil)
            return
        }

        let title = payload.title ?? ""
        let artist = payload.artist ?? ""
        if title.isEmpty && artist.isEmpty {
            onUpdate?(nil, nil)
            return
        }

        let artHash = payload.artworkHash ?? 0
        if artHash == 0 {
            cachedArtworkHash = 0
            cachedArtwork = nil
            cachedAccent = .defaultAccent
        } else if let b64 = payload.artworkBase64,
                  let imgData = Data(base64Encoded: b64),
                  let image = ColorExtractor.downsampleImage(from: imgData, maxPixelSize: 160) ?? NSImage(data: imgData) {
            cachedArtworkHash = artHash
            cachedArtwork = image
            cachedAccent = ColorExtractor.extractVibrantAccent(from: image)
        } else if artHash != cachedArtworkHash {
            cachedArtworkHash = artHash
        }

        let track = NowPlayingTrack(
            title: title,
            artist: artist,
            album: payload.album ?? "",
            duration: payload.duration ?? 0,
            elapsedTime: payload.elapsedTime ?? 0,
            playbackRate: payload.playbackRate ?? 0,
            timestamp: Date(timeIntervalSince1970: payload.timestamp ?? Date().timeIntervalSince1970),
            isPlaying: payload.isPlaying ?? false,
            bundleIdentifier: payload.bundleIdentifier,
            artworkHash: cachedArtworkHash,
            accentColor: cachedAccent,
            shuffleMode: ShuffleMode(rawValue: payload.shuffleMode ?? 0) ?? .unknown,
            repeatMode: RepeatMode(rawValue: payload.repeatMode ?? 0) ?? .unknown
        )

        onUpdate?(track, cachedArtwork)
    }
}
