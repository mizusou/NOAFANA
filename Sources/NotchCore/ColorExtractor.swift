import AppKit
import CoreGraphics
import Foundation
import ImageIO

public struct RGBAColor: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public static let defaultAccent = RGBAColor(r: 0.48, g: 0.63, b: 0.97)
}

public enum ColorExtractor {
    /// Downsamples raw image data to a small pixel buffer to minimize memory retention.
    public static func downsampleImage(from data: Data, maxPixelSize: Int = 160) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return nil
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }

        let size = NSSize(width: cgImage.width, height: cgImage.height)
        return NSImage(cgImage: cgImage, size: size)
    }

    /// Extracts a vibrant, legible accent color suitable for dark notch backgrounds.
    public static func extractVibrantAccent(from cgImage: CGImage) -> RGBAColor {
        let width = 16
        let height = 16
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return .defaultAccent
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var bestScore: Double = -1
        var bestR: Double = 0.48
        var bestG: Double = 0.63
        var bestB: Double = 0.97

        var sumR: Double = 0
        var sumG: Double = 0
        var sumB: Double = 0
        var count: Double = 0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Double(pixels[i + 3]) / 255.0
            if a < 0.25 { continue }

            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0

            sumR += r
            sumG += g
            sumB += b
            count += 1

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC
            let saturation = maxC > 0 ? delta / maxC : 0
            let brightness = maxC

            // Favor colorful, medium-bright pixels that read crisply on #000000
            if brightness < 0.14 { continue }
            let brightnessPenalty = brightness > 0.95 ? 0.8 : 1.0
            let score = (saturation * 2.2 + 0.15) * brightness * brightnessPenalty

            if score > bestScore {
                bestScore = score
                bestR = r
                bestG = g
                bestB = b
            }
        }

        if bestScore < 0.18, count > 0 {
            let avgR = sumR / count
            let avgG = sumG / count
            let avgB = sumB / count
            return boostForDarkBackground(r: avgR, g: avgG, b: avgB)
        }

        return boostForDarkBackground(r: bestR, g: bestG, b: bestB)
    }

    public static func extractVibrantAccent(from image: NSImage?) -> RGBAColor {
        guard let image,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .defaultAccent
        }
        return extractVibrantAccent(from: cgImage)
    }

    public static func color(fromHex hex: String) -> RGBAColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let int = UInt64(cleaned, radix: 16) else {
            return .defaultAccent
        }
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        return RGBAColor(r: r, g: g, b: b)
    }

    public static func hexString(from color: RGBAColor) -> String {
        let r = Int(min(max(color.r, 0), 1) * 255.0)
        let g = Int(min(max(color.g, 0), 1) * 255.0)
        let b = Int(min(max(color.b, 0), 1) * 255.0)
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private static func boostForDarkBackground(r: Double, g: Double, b: Double) -> RGBAColor {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        if maxC < 0.08 {
            return RGBAColor(r: 0.72, g: 0.78, b: 0.90)
        }
        // Ensure minimum luminance so bars never disappear into #000000
        let targetMinBrightness = 0.58
        let scale = maxC < targetMinBrightness ? (targetMinBrightness / maxC) : 1.0
        var nr = min(r * scale, 1.0)
        var ng = min(g * scale, 1.0)
        var nb = min(b * scale, 1.0)

        // Slight saturation lift when nearly grayscale but not purely neutral
        if maxC - minC > 0.04 {
            let avg = (nr + ng + nb) / 3.0
            nr = min(max(avg + (nr - avg) * 1.18, 0), 1)
            ng = min(max(avg + (ng - avg) * 1.18, 0), 1)
            nb = min(max(avg + (nb - avg) * 1.18, 0), 1)
        }

        return RGBAColor(r: nr, g: ng, b: nb)
    }
}
