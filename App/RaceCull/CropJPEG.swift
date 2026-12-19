import CoreGraphics
import Foundation
import ImageIO
import RaceCullCore
import UniformTypeIdentifiers

enum CropJPEG {
    /// Full-size upright bitmap of the copied JPEG. Orientation is applied so Vision and the crop match the viewer.
    static func uprightImage(url: URL) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        let width = (properties?[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        let maxPixel = max(width, height, 256)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func detectFaces(url: URL) throws -> (image: CGImage, faces: [FaceObservation], size: PixelSize) {
        guard let image = uprightImage(url: url) else {
            throw ImageLoadError.unreadable
        }
        let faces = try VisionFaceDetector.detect(in: image)
        return (image, faces, PixelSize(width: image.width, height: image.height))
    }

    /// Crops the upright bitmap and writes a high-quality JPEG, copying camera metadata where practical.
    static func jpegData(image: CGImage, crop: NormRect, sourceURL: URL) -> Data? {
        let size = PixelSize(width: image.width, height: image.height)
        let pixel = RunnerCrop.pixelRect(crop: crop, image: size)
        let rect = CGRect(x: pixel.x, y: pixel.y, width: pixel.width, height: pixel.height)
        guard let cropped = image.cropping(to: rect) else { return nil }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }

        var properties = sourceProperties(url: sourceURL)
        properties[kCGImagePropertyOrientation] = 1
        properties[kCGImagePropertyPixelWidth] = cropped.width
        properties[kCGImagePropertyPixelHeight] = cropped.height
        properties[kCGImageDestinationLossyCompressionQuality] = 0.92
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        CGImageDestinationAddImage(destination, cropped, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func sourceProperties(url: URL) -> [CFString: Any] {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return [:]
        }
        return raw
    }
}
