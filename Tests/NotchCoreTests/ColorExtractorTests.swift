import CoreGraphics
import Testing
@testable import NotchCore

@Suite("Color Extractor")
struct ColorExtractorTests {
    @Test("Extracts vibrant blue from blue test bitmap")
    func extractsDominantBlue() throws {
        let cgImage = makeSolidImage(r: 40, g: 110, b: 245, a: 255)
        let extracted = ColorExtractor.extractVibrantAccent(from: cgImage)
        #expect(extracted.b > extracted.r)
        #expect(extracted.b > 0.6)
    }

    @Test("Boosts very dark images so visualizer remains visible on black")
    func boostsVeryDarkImage() throws {
        let cgImage = makeSolidImage(r: 5, g: 6, b: 8, a: 255)
        let extracted = ColorExtractor.extractVibrantAccent(from: cgImage)
        #expect(max(extracted.r, extracted.g, extracted.b) >= 0.5)
    }

    @Test("Hex round-trip preserves RGB components")
    func hexRoundTrip() {
        let original = RGBAColor(r: 0.48, g: 0.63, b: 0.97)
        let hex = ColorExtractor.hexString(from: original)
        let decoded = ColorExtractor.color(fromHex: hex)
        #expect(abs(decoded.r - original.r) < 0.01)
        #expect(abs(decoded.g - original.g) < 0.01)
        #expect(abs(decoded.b - original.b) < 0.01)
    }

    private func makeSolidImage(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> CGImage {
        let width = 8
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i] = r
            pixels[i + 1] = g
            pixels[i + 2] = b
            pixels[i + 3] = a
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return context.makeImage()!
    }
}
