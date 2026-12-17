import Foundation

public struct ExposureStats: Equatable, Sendable {
    /// Mean luminance, 0...1.
    public var mean: Double
    /// Standard deviation of the 8-bit samples (0...255 scale).
    public var stdDev: Double
    /// Fraction of pixels at or above the highlight cutoff.
    public var highlightClip: Double
    /// Fraction of pixels at or below the shadow cutoff.
    public var shadowClip: Double
}

enum ExposureMeter {
    static func measure(image: GrayImage, highlightCutoff: Double, shadowCutoff: Double) -> ExposureStats {
        let count = image.pixels.count
        guard count > 0 else {
            return ExposureStats(mean: 0, stdDev: 0, highlightClip: 0, shadowClip: 0)
        }
        let high = UInt8(MathSupport.clamp(highlightCutoff) * 255)
        let low = UInt8(MathSupport.clamp(shadowCutoff) * 255)
        var sum = 0.0
        var sumSquares = 0.0
        var highlights = 0
        var shadows = 0
        for pixel in image.pixels {
            let value = Double(pixel)
            sum += value
            sumSquares += value * value
            if pixel >= high { highlights += 1 }
            if pixel <= low { shadows += 1 }
        }
        let n = Double(count)
        let mean = sum / n
        let variance = max(0, sumSquares / n - mean * mean)
        return ExposureStats(
            mean: mean / 255,
            stdDev: MathSupport.squareRoot(variance),
            highlightClip: Double(highlights) / n,
            shadowClip: Double(shadows) / n
        )
    }

    static func meanLuma(image: GrayImage, rect: NormRect) -> Double {
        let clamped = rect.clampedToUnitSquare()
        let x0 = max(0, min(image.width, Int(clamped.x * Double(image.width))))
        let y0 = max(0, min(image.height, Int(clamped.y * Double(image.height))))
        let x1 = max(x0, min(image.width, Int((clamped.maxX * Double(image.width)).rounded(.up))))
        let y1 = max(y0, min(image.height, Int((clamped.maxY * Double(image.height)).rounded(.up))))
        guard x1 > x0, y1 > y0 else { return 0 }
        var sum = 0.0
        var n = 0
        let step = max(1, min(4, (x1 - x0) / 40))
        let width = image.width
        image.pixels.withUnsafeBufferPointer { buffer in
            var y = y0
            while y < y1 {
                var x = x0
                while x < x1 {
                    sum += Double(buffer[y * width + x])
                    n += 1
                    x += step
                }
                y += step
            }
        }
        guard n > 0 else { return 0 }
        return sum / Double(n) / 255
    }

    /// 1 when the face sits in a usable midtone band, 0 when it is crushed or blown.
    static func faceExposureGoodness(_ mean: Double) -> Double {
        if mean >= 0.34 && mean <= 0.68 { return 1 }
        if mean < 0.34 {
            return MathSupport.clamp((mean - 0.05) / (0.34 - 0.05))
        }
        return MathSupport.clamp((0.95 - mean) / (0.95 - 0.68))
    }

    static func misfireScore(sharpest: Double, sharpMinimum: Double, stdDev: Double, mean: Double) -> Double {
        if mean < 0.02 || mean > 0.98 { return 1 }
        let detailPoor = 1 - MathSupport.clamp(sharpest / max(sharpMinimum, 1))
        // A real scene still has tonal range when it is merely soft. A misfire does not.
        let contrastPoor = 1 - MathSupport.clamp(stdDev / 18)
        return MathSupport.clamp(detailPoor * contrastPoor)
    }
}
