import Accelerate
import CoreAudio
import Foundation
import Observation
import os

/// Pure FFT helper for converting time-domain mono PCM samples into normalized frequency bands.
public final class AudioSpectrumProcessor: @unchecked Sendable {
    public static let fftSize = 512
    private static let log2n = vDSP_Length(9) // 2^9 = 512
    private static let halfN = fftSize / 2

    private let fftSetup: FFTSetup
    private var window = [Float](repeating: 0, count: fftSize)
    private var windowed = [Float](repeating: 0, count: fftSize)
    private var real = [Float](repeating: 0, count: halfN)
    private var imag = [Float](repeating: 0, count: halfN)
    private var magnitudes = [Float](repeating: 0, count: halfN)
    private var binRanges: [(Int, Int)] = []
    private var cachedSampleRate: Double = -1
    private var cachedBandCount: Int = -1

    public init() {
        self.fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))!
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    private func ensureBinRanges(sampleRate: Double, bandCount: Int) {
        guard cachedBandCount != bandCount || abs(cachedSampleRate - sampleRate) > 1.0 else {
            return
        }
        cachedSampleRate = sampleRate
        cachedBandCount = bandCount

        let nyquist = max(sampleRate * 0.5, 1_000)
        let minFreq = 60.0
        let maxFreq = min(10_000.0, nyquist)
        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)

        binRanges.removeAll(keepingCapacity: true)
        for i in 0..<bandCount {
            let f0 = pow(10.0, logMin + (logMax - logMin) * (Double(i) / Double(bandCount)))
            let f1 = pow(10.0, logMin + (logMax - logMin) * (Double(i + 1) / Double(bandCount)))
            let b0 = max(1, min(Self.halfN - 1, Int(f0 / nyquist * Double(Self.halfN))))
            let b1 = max(b0 + 1, min(Self.halfN, Int(ceil(f1 / nyquist * Double(Self.halfN)))))
            binRanges.append((b0, b1))
        }
    }

    /// Returns `bandCount` values normalized to `0...1` across logarithmically spaced frequency bins.
    public func computeBands(
        samples: [Float],
        sampleRate: Double = 48_000,
        bandCount: Int = 4,
        reactivity: Double = 1.0
    ) -> [Float] {
        var output = [Float](repeating: 0, count: min(max(bandCount, 3), 7))
        computeBands(samples: samples, sampleRate: sampleRate, bandCount: bandCount, reactivity: reactivity, into: &output)
        return output
    }

    /// Zero-allocation variant writing `bandCount` normalized frequency bands (`0...1`) into `output`.
    public func computeBands(
        samples: [Float],
        sampleRate: Double = 48_000,
        bandCount: Int = 4,
        reactivity: Double = 1.0,
        into output: inout [Float]
    ) {
        let count = min(max(bandCount, 3), 7)
        if output.count != count {
            output = [Float](repeating: 0, count: count)
        }
        guard samples.count >= Self.fftSize else {
            for i in 0..<count { output[i] = 0 }
            return
        }

        // Apply Hann window to the latest fftSize samples.
        samples.withUnsafeBufferPointer { srcPtr in
            let offset = samples.count - Self.fftSize
            vDSP_vmul(srcPtr.baseAddress! + offset, 1, window, 1, &windowed, 1, vDSP_Length(Self.fftSize))
        }

        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                windowed.withUnsafeBufferPointer { winPtr in
                    winPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.halfN) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(Self.halfN))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(Self.halfN))
            }
        }

        var scale = Float(1.0 / Double(Self.fftSize))
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(Self.halfN))

        ensureBinRanges(sampleRate: sampleRate, bandCount: count)
        let gain = Float(min(max(reactivity, 0.2), 3.0))

        for i in 0..<count {
            let (b0, b1) = binRanges[i]

            var peak: Float = 0
            for bin in b0..<b1 {
                if magnitudes[bin] > peak {
                    peak = magnitudes[bin]
                }
            }

            // Slight tilt compensation so highs feel as lively as bass without clipping.
            let tilt: Float = 1.0 + Float(i) * 0.35
            let raw = peak * tilt * gain * 6.5
            // Soft compression curve matching iOS Dynamic Island bar dynamics.
            let compressed = raw / (1.0 + raw * 0.65)
            output[i] = min(max(compressed, 0), 1)
        }
    }
}

/// Optional, lazy-allocated Core Audio Process Tap for real system-audio visualizer reactivity.
/// Zero resources or permissions are requested unless the user enables `reactiveVisualizer`.
@MainActor
@Observable
public final class AudioSpectrumMonitor {
    public private(set) var isRunning = false
    public private(set) var hasReceivedSignal = false
    public private(set) var lastError: String?

    @ObservationIgnored private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var ioProcID: AudioDeviceIOProcID?
    @ObservationIgnored private var sampleRate: Double = 48_000

    @ObservationIgnored private let ringBuffer: RingSampleBuffer
    @ObservationIgnored private var processor: AudioSpectrumProcessor?
    @ObservationIgnored private var scratchSamples = [Float](repeating: 0, count: AudioSpectrumProcessor.fftSize)
    @ObservationIgnored private var rawBands = [Float](repeating: 0, count: 7)
    @ObservationIgnored private var smoothedBands = [Float](repeating: 0, count: 7)

    public init() {
        self.ringBuffer = RingSampleBuffer(capacity: AudioSpectrumProcessor.fftSize * 2)
    }

    public func setActive(_ active: Bool) {
        if active {
            startIfNeeded()
        } else {
            stop()
        }
    }

    public func applyRemoteStatus(isRunning: Bool, lastError: String?) {
        self.isRunning = isRunning
        self.lastError = lastError
    }

    public func startIfNeeded() {
        guard !isRunning else { return }
        lastError = nil

        guard #available(macOS 14.2, *) else {
            lastError = "Requires macOS 14.2 or later."
            return
        }

        if processor == nil {
            processor = AudioSpectrumProcessor()
        }

        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tapDescription.uuid = UUID()
        tapDescription.muteBehavior = .unmuted
        tapDescription.isPrivate = true
        tapDescription.isMixdown = true

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &createdTapID)
        guard tapStatus == noErr, createdTapID != AudioObjectID(kAudioObjectUnknown) else {
            lastError = "Audio tap unavailable (status \(tapStatus)). Check System Audio Recording permission."
            return
        }
        tapID = createdTapID

        let tapUID = tapDescription.uuid.uuidString
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "noafana-spectrum-tap",
            kAudioAggregateDeviceUIDKey: "com.tomas.noafana.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var createdAggID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &createdAggID)
        guard aggStatus == noErr, createdAggID != AudioObjectID(kAudioObjectUnknown) else {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
            lastError = "Failed to create audio aggregate device (status \(aggStatus))."
            return
        }
        aggregateDeviceID = createdAggID

        // Read actual nominal sample rate from the aggregate device.
        var sr: Float64 = 48_000
        var srSize = UInt32(MemoryLayout<Float64>.size)
        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(aggregateDeviceID, &srAddr, 0, nil, &srSize, &sr) == noErr, sr > 8_000 {
            sampleRate = sr
        }

        let ring = self.ringBuffer
        let ioQueue = DispatchQueue(label: "com.tomas.noafana.audio-tap", qos: .utility)
        let (procStatus, createdProcID) = Self.createIOProc(
            deviceID: aggregateDeviceID,
            queue: ioQueue,
            ring: ring
        )
        guard procStatus == noErr, let createdProcID else {
            destroyAudioObjects()
            lastError = "Failed to create audio IO proc (status \(procStatus))."
            return
        }
        ioProcID = createdProcID

        let startStatus = AudioDeviceStart(aggregateDeviceID, createdProcID)
        guard startStatus == noErr else {
            destroyAudioObjects()
            lastError = "Failed to start audio tap (status \(startStatus))."
            return
        }

        isRunning = true
    }

    public func stop() {
        guard isRunning || tapID != AudioObjectID(kAudioObjectUnknown) || aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) else {
            return
        }
        isRunning = false
        hasReceivedSignal = false
        destroyAudioObjects()
        ringBuffer.reset()
        for i in smoothedBands.indices {
            smoothedBands[i] = 0
        }
    }

    private nonisolated static func createIOProc(
        deviceID: AudioObjectID,
        queue: DispatchQueue,
        ring: RingSampleBuffer
    ) -> (OSStatus, AudioDeviceIOProcID?) {
        var createdProcID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&createdProcID, deviceID, queue) { _, inInputData, _, _, _ in
            ring.append(audioBufferList: inInputData)
        }
        return (status, createdProcID)
    }

    private func destroyAudioObjects() {
        if let procID = ioProcID, aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioDeviceStop(aggregateDeviceID, procID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
        }
        ioProcID = nil

        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }

        if tapID != AudioObjectID(kAudioObjectUnknown) {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    /// Computes and smooths `bandCount` frequency bars (`0...1`).
    public func sampleBands(bandCount: Int, reactivity: Double) -> [Float] {
        var result = [Float](repeating: 0, count: min(max(bandCount, 3), 7))
        sampleBands(into: &result, bandCount: bandCount, reactivity: reactivity)
        return result
    }

    /// Zero-allocation variant writing `bandCount` smoothed frequency bars (`0...1`) into `output`.
    public func sampleBands(into output: inout [Float], bandCount: Int, reactivity: Double) {
        let count = min(max(bandCount, 3), 7)
        if output.count != count {
            output = [Float](repeating: 0, count: count)
        }
        guard isRunning, let processor else {
            for i in 0..<count { output[i] = 0 }
            return
        }

        let peak = ringBuffer.readLatest(into: &scratchSamples)
        if peak > 0.0005 && !hasReceivedSignal {
            hasReceivedSignal = true
        }

        processor.computeBands(
            samples: scratchSamples,
            sampleRate: sampleRate,
            bandCount: count,
            reactivity: reactivity,
            into: &rawBands
        )

        // Reactivity also scales attack/release speed so higher reactivity feels snappier.
        let r = min(max(reactivity, 0.25), 2.5)
        let attack = Float(min(0.35 + r * 0.28, 0.92))
        let release = Float(min(0.14 + r * 0.14, 0.45))

        for i in 0..<count {
            let target = rawBands[i]
            let prev = smoothedBands[i]
            let factor = target > prev ? attack : release
            let next = prev + (target - prev) * factor
            smoothedBands[i] = next
            output[i] = next
        }
    }
}

/// Lock-protected fixed-size PCM ring buffer shared between HAL audio callback and visualizer timer.
private final class RingSampleBuffer: @unchecked Sendable {
    private struct BufferState {
        var storage: [Float]
        var writeIndex = 0
    }

    private let capacity: Int
    private let lock: OSAllocatedUnfairLock<BufferState>

    init(capacity: Int) {
        let cap = max(capacity, 512)
        self.capacity = cap
        self.lock = OSAllocatedUnfairLock(initialState: BufferState(storage: [Float](repeating: 0, count: cap)))
    }

    func reset() {
        lock.withLock { state in
            for i in state.storage.indices {
                state.storage[i] = 0
            }
            state.writeIndex = 0
        }
    }

    func append(audioBufferList: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
        guard let first = abl.first, let rawData = first.mData, first.mDataByteSize > 0 else { return }

        let channels = max(Int(first.mNumberChannels), 1)
        let totalFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        let frameCount = totalFloats / channels
        guard frameCount > 0 else { return }

        let floatPtr = rawData.assumingMemoryBound(to: Float.self)
        let cap = capacity

        lock.withLockUnchecked { state in
            if channels == 1 && abl.count == 1 {
                for f in 0..<frameCount {
                    state.storage[state.writeIndex] = floatPtr[f]
                    state.writeIndex = (state.writeIndex + 1) % cap
                }
            } else if abl.count > 1 {
                let numBufs = abl.count
                for f in 0..<frameCount {
                    var sum: Float = 0
                    var activeBufs = 0
                    for b in 0..<numBufs {
                        let bFrames = Int(abl[b].mDataByteSize) / MemoryLayout<Float>.size
                        if f < bFrames, let d = abl[b].mData {
                            sum += d.assumingMemoryBound(to: Float.self)[f]
                            activeBufs += 1
                        }
                    }
                    state.storage[state.writeIndex] = activeBufs > 0 ? (sum / Float(activeBufs)) : 0
                    state.writeIndex = (state.writeIndex + 1) % cap
                }
            } else {
                for f in 0..<frameCount {
                    var sum: Float = 0
                    let base = f * channels
                    for c in 0..<channels {
                        sum += floatPtr[base + c]
                    }
                    state.storage[state.writeIndex] = sum / Float(channels)
                    state.writeIndex = (state.writeIndex + 1) % cap
                }
            }
        }
    }

    func readLatest(into output: inout [Float]) -> Float {
        let count = min(output.count, capacity)
        var peak: Float = 0

        lock.withLockUnchecked { state in
            let start = (state.writeIndex - count + capacity) % capacity
            for i in 0..<count {
                let s = state.storage[(start + i) % capacity]
                output[i] = s
                let a = abs(s)
                if a > peak { peak = a }
            }
        }

        return peak
    }
}
