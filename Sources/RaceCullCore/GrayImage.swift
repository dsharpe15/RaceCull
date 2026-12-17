import Foundation

/// 8-bit grayscale image. Row 0 is the bottom row, so y lines up with Vision.
public struct GrayImage: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        if pixels.count == width * height {
            self.pixels = pixels
        } else {
            var fitted = Array(pixels.prefix(width * height))
            if fitted.count < width * height {
                fitted.append(contentsOf: repeatElement(0, count: width * height - fitted.count))
            }
            self.pixels = fitted
        }
    }

    public static func filled(width: Int, height: Int, value: UInt8) -> GrayImage {
        GrayImage(width: width, height: height, pixels: [UInt8](repeating: value, count: width * height))
    }

    func pixel(_ x: Int, _ y: Int) -> UInt8 {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return pixels[y * width + x]
    }
}
