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
    /// Above this, a single in-memory copy of the JPEG could pressure a 4 GB iPad, so the streamed path is used.
    static let singleReadByteCap: Int64 = 48 * 1024 * 1024

    static func header(of url: URL) throws -> PhotoHeader {
        let size = try fileSize(of: url)
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return PhotoHeader(fileSize: size, dateTimeOriginal: "", pixelWidth: 0, pixelHeight: 0)
        }
        return header(from: properties, fileSize: size)
    }

    /// EXIF and pixel size from JPEG bytes already read off the card.
    static func header(from data: Data, fileSize: Int64) -> PhotoHeader {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return PhotoHeader(fileSize: fileSize, dateTimeOriginal: "", pixelWidth: 0, pixelHeight: 0)
        }
        return header(from: properties, fileSize: fileSize)
    }

    static func thumbnail(of url: URL, maxPixel: Int) throws -> DecodedPhoto {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            throw ImageLoadError.unreadable
        }
        return try thumbnail(from: source, maxPixel: maxPixel)
    }

    /// Analysis thumbnail decoded from the same in-memory JPEG used for the EXIF header and the copy.
    static func thumbnail(from data: Data, maxPixel: Int) throws -> DecodedPhoto {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            throw ImageLoadError.unreadable
        }
        return try thumbnail(from: source, maxPixel: maxPixel)
    }

    static func fileSize(of url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values.fileSize { return Int64(size) }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Row 0 of the buffer is the bottom row, matching Vision's coordinate space.
    /// DeviceGray keeps the same pixels the exposure and Laplacian thresholds were tuned on.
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

    private static func thumbnail(from source: CGImageSource, maxPixel: Int) throws -> DecodedPhoto {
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

    private static func header(from properties: [String: Any], fileSize: Int64) -> PhotoHeader {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let date = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String ?? ""
        return PhotoHeader(
            fileSize: fileSize,
            dateTimeOriginal: date,
            pixelWidth: integer(properties[kCGImagePropertyPixelWidth as String]),
            pixelHeight: integer(properties[kCGImagePropertyPixelHeight as String])
        )
    }

    private static func integer(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? value as? Int ?? 0
    }
}
