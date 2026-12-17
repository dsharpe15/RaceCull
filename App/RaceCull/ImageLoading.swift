import CoreGraphics
import Foundation
import ImageIO
import RaceCullCore

struct PhotoHeader {
    var fileSize: Int64
    var dateTimeOriginal: String
    var pixelWidth: Int
    var pixelHeight: Int
}

struct DecodedPhoto {
    var color: CGImage
    var gray: GrayImage
}

enum ImageLoadError: Error {
    case unreadable
}

enum ImageLoading {
    static func header(of url: URL) throws -> PhotoHeader {
        let size = try fileSize(of: url)
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return PhotoHeader(fileSize: size, dateTimeOriginal: "", pixelWidth: 0, pixelHeight: 0)
        }
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let date = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String ?? ""
        return PhotoHeader(
            fileSize: size,
            dateTimeOriginal: date,
            pixelWidth: integer(properties[kCGImagePropertyPixelWidth as String]),
            pixelHeight: integer(properties[kCGImagePropertyPixelHeight as String])
        )
    }

    static func thumbnail(of url: URL, maxPixel: Int) throws -> DecodedPhoto {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            throw ImageLoadError.unreadable
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(256, maxPixel),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            throw ImageLoadError.unreadable
        }
        return DecodedPhoto(color: image, gray: grayscale(image))
    }

    static func fileSize(of url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values.fileSize { return Int64(size) }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Row 0 of the buffer is the bottom row, matching Vision's coordinate space.
    static func grayscale(_ image: CGImage) -> GrayImage {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else {
            return GrayImage(width: 0, height: 0, pixels: [])
        }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let space = CGColorSpaceCreateDeviceGray()
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: space,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    private static func integer(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? value as? Int ?? 0
    }
}
