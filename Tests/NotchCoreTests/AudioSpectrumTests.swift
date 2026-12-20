import Foundation
import Testing
@testable import NotchCore

@Suite("Audio Spectrum Processor")
struct AudioSpectrumTests {
    @Test("Silence returns zeroed bands")
    func silenceReturnsZeros() {
        let processor = AudioSpectrumProcessor()
        let samples = [Float](repeating: 0, count: AudioSpectrumProcessor.fftSize)
        let bands = processor.computeBands(samples: samples, sampleRate: 48_000, bandCount: 4, reactivity: 1.0)
        #expect(bands.count == 4)
        #expect(bands.allSatisfy { $0 == 0 })
    }

    @Test("Low-frequency sine peaks in bass band and high-frequency peaks in upper band")
    func frequencySeparation() {
        let processor = AudioSpectrumProcessor()
        let n = AudioSpectrumProcessor.fftSize
        let sr = 48_000.0

        let bassSamples = (0..<n).map { i -> Float in
            Float(sin(2.0 * .pi * 150.0 * Double(i) / sr)) * 0.5
        }
        let bassBands = processor.computeBands(samples: bassSamples, sampleRate: sr, bandCount: 4, reactivity: 1.0)
        #expect(bassBands[0] > bassBands[3])
        #expect(bassBands[0] > 0.2)

        let trebleSamples = (0..<n).map { i -> Float in
            Float(sin(2.0 * .pi * 4_500.0 * Double(i) / sr)) * 0.5
        }
        let trebleBands = processor.computeBands(samples: trebleSamples, sampleRate: sr, bandCount: 4, reactivity: 1.0)
        #expect(trebleBands[3] > trebleBands[0])
        #expect(trebleBands[3] > 0.2)
    }

    @Test("Higher reactivity produces stronger band amplitude")
    func reactivityScalesAmplitude() {
        let processor = AudioSpectrumProcessor()
        let n = AudioSpectrumProcessor.fftSize
        let sr = 48_000.0
        let samples = (0..<n).map { i -> Float in
            Float(sin(2.0 * .pi * 500.0 * Double(i) / sr)) * 0.15
        }

        let low = processor.computeBands(samples: samples, sampleRate: sr, bandCount: 4, reactivity: 0.4)
        let high = processor.computeBands(samples: samples, sampleRate: sr, bandCount: 4, reactivity: 2.0)

        let lowMax = low.max() ?? 0
        let highMax = high.max() ?? 0
        #expect(highMax > lowMax)
    }
}
