import Foundation

/// Pixel size of a decoded JPEG, used only for crop math.
public struct PixelSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var shortEdge: Int { min(width, height) }
    public var megapixels: Double { Double(max(0, width) * max(0, height)) / 1_000_000 }
}

/// Integer crop in image pixels. Origin is the top-left, matching a decoded bitmap.
public struct PixelRect: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Portrait race-photo crop around one runner. Pure math, no image decoding.
public enum RunnerCrop {
    /// Width : height. 2:3 is a standard vertical race-photo print.
    public static let aspectWidth = 2.0
    public static let aspectHeight = 3.0
    public static var aspectRatio: Double { aspectWidth / aspectHeight }

    /// Headroom above the face, as a fraction of face height.
    public static let headroomFactor = 0.38
    /// Extra frame below the face so the chest bib stays in the crop.
    public static let bibFactor = 1.85
    /// Side padding as a fraction of face width.
    public static let sideFactor = 0.55

    public static let smallShortEdge = 1200
    public static let smallMegapixels = 2.5
    public static let smallCropWarning = "Small crop — may look soft if printed"
    public static let noFaceMessage = "No face detected"

    /// Frames a 2:3 crop around the face, with headroom and the chest bib.
    /// `face` uses Vision coordinates (origin bottom-left). The result does too.
    public static func frame(face: NormRect, image: PixelSize) -> NormRect {
        let imageWidth = Double(max(image.width, 1))
        let imageHeight = Double(max(image.height, 1))
        let faceWidthPx = max(face.width, 0.01) * imageWidth
        let faceHeightPx = max(face.height, 0.01) * imageHeight

        let padX = faceWidthPx * sideFactor
        let headroom = faceHeightPx * headroomFactor
        let bib = faceHeightPx * bibFactor

        var widthPx = faceWidthPx + padX * 2
        var heightPx = faceHeightPx + headroom + bib
        fitAspect(width: &widthPx, height: &heightPx)

        // If the ideal crop is larger than the photo, shrink it and keep 2:3.
        let maxWidth = imageWidth
        let maxHeight = imageHeight
        if widthPx > maxWidth {
            widthPx = maxWidth
            heightPx = widthPx / aspectRatio
        }
        if heightPx > maxHeight {
            heightPx = maxHeight
            widthPx = heightPx * aspectRatio
        }
        if widthPx > maxWidth {
            widthPx = maxWidth
            heightPx = min(maxHeight, widthPx / aspectRatio)
        }

        let faceMidX = (face.x + face.width / 2) * imageWidth
        let faceTop = (face.y + face.height) * imageHeight
        var xPx = faceMidX - widthPx / 2
        // Place the top of the crop above the face by the headroom, then clamp.
        var topPx = (imageHeight - faceTop) - headroom
        if topPx < 0 { topPx = 0 }
        if topPx + heightPx > imageHeight { topPx = imageHeight - heightPx }
        if xPx < 0 { xPx = 0 }
        if xPx + widthPx > imageWidth { xPx = imageWidth - widthPx }

        let visionY = (imageHeight - (topPx + heightPx)) / imageHeight
        return NormRect(
            x: xPx / imageWidth,
            y: visionY,
            width: widthPx / imageWidth,
            height: heightPx / imageHeight
        ).clampedToUnitSquare()
    }

    /// Moves the crop by a normalized delta and keeps it inside the photo.
    public static func nudged(_ crop: NormRect, dx: Double, dy: Double) -> NormRect {
        var moved = crop
        moved.x += dx
        moved.y += dy
        return clamped(moved)
    }

    /// Scales the crop around its center, keeping 2:3, then clamps to the photo.
    public static func resized(_ crop: NormRect, scale: Double, image: PixelSize) -> NormRect {
        let factor = max(scale, 0.15)
        let imageWidth = Double(max(image.width, 1))
        let imageHeight = Double(max(image.height, 1))
        var widthPx = crop.width * imageWidth * factor
        var heightPx = crop.height * imageHeight * factor
        fitAspect(width: &widthPx, height: &heightPx)
        if widthPx > imageWidth {
            widthPx = imageWidth
            heightPx = widthPx / aspectRatio
        }
        if heightPx > imageHeight {
            heightPx = imageHeight
            widthPx = heightPx * aspectRatio
        }
        let minWidth = min(imageWidth, max(32, imageWidth * 0.08))
        if widthPx < minWidth {
            widthPx = minWidth
            heightPx = widthPx / aspectRatio
            if heightPx > imageHeight {
                heightPx = imageHeight
                widthPx = heightPx * aspectRatio
            }
        }
        let midX = (crop.x + crop.width / 2) * imageWidth
        let midY = (crop.y + crop.height / 2) * imageHeight
        var xPx = midX - widthPx / 2
        var yPx = midY - heightPx / 2
        if xPx < 0 { xPx = 0 }
        if yPx < 0 { yPx = 0 }
        if xPx + widthPx > imageWidth { xPx = imageWidth - widthPx }
        if yPx + heightPx > imageHeight { yPx = imageHeight - heightPx }
        return NormRect(
            x: xPx / imageWidth,
            y: yPx / imageHeight,
            width: widthPx / imageWidth,
            height: heightPx / imageHeight
        )
    }

    public static func clamped(_ crop: NormRect) -> NormRect {
        var width = min(max(crop.width, 0), 1)
        var height = min(max(crop.height, 0), 1)
        var x = crop.x
        var y = crop.y
        if x < 0 { x = 0 }
        if y < 0 { y = 0 }
        if x + width > 1 { x = 1 - width }
        if y + height > 1 { y = 1 - height }
        if x < 0 { x = 0 }
        if y < 0 { y = 0 }
        width = min(width, 1 - x)
        height = min(height, 1 - y)
        return NormRect(x: x, y: y, width: width, height: height)
    }

    /// Converts a Vision-normalized crop (origin bottom-left) into top-left pixels.
    public static func pixelRect(crop: NormRect, image: PixelSize) -> PixelRect {
        let width = max(image.width, 1)
        let height = max(image.height, 1)
        let clampedCrop = clamped(crop)
        var x = Int((clampedCrop.x * Double(width)).rounded(.down))
        var yTop = Int(((1 - clampedCrop.maxY) * Double(height)).rounded(.down))
        var w = Int((clampedCrop.width * Double(width)).rounded())
        var h = Int((clampedCrop.height * Double(height)).rounded())
        if w < 1 { w = 1 }
        if h < 1 { h = 1 }
        if x < 0 { x = 0 }
        if yTop < 0 { yTop = 0 }
        if x + w > width { x = max(0, width - w) }
        if yTop + h > height { yTop = max(0, height - h) }
        w = min(w, width - x)
        h = min(h, height - yTop)
        return PixelRect(x: x, y: yTop, width: max(1, w), height: max(1, h))
    }

    public static func outputSize(crop: NormRect, image: PixelSize) -> PixelSize {
        let rect = pixelRect(crop: crop, image: image)
        return PixelSize(width: rect.width, height: rect.height)
    }

    public static func isSmall(_ size: PixelSize) -> Bool {
        size.shortEdge < smallShortEdge || size.megapixels < smallMegapixels
    }

    public static func warning(for size: PixelSize) -> String? {
        isSmall(size) ? smallCropWarning : nil
    }

    /// `DSC00001.JPG` becomes `DSC00001_crop1.JPG`, then `_crop2`, never overwriting.
    public static func nextFilename(original: String, used: Set<String>) -> String {
        let ext = (original as NSString).pathExtension
        let base = (original as NSString).deletingPathExtension
        let usedLower = Set(used.map { $0.lowercased() })
        var index = 1
        while index < 100_000 {
            let candidate = ext.isEmpty ? "\(base)_crop\(index)" : "\(base)_crop\(index).\(ext)"
            if !usedLower.contains(candidate.lowercased()) { return candidate }
            index += 1
        }
        return ext.isEmpty ? "\(base)_crop\(index)" : "\(base)_crop\(index).\(ext)"
    }

    private static func fitAspect(width: inout Double, height: inout Double) {
        let current = width / max(height, 0.0001)
        if current > aspectRatio {
            height = width / aspectRatio
        } else {
            width = height * aspectRatio
        }
    }
}

public enum PhotoCropError: Error, Equatable, CustomStringConvertible {
    case dryRun
    case noCopiedFile
    case unsafePath
    case missingFile
    case outsideRunFolder
    case emptyCrop
    case writeFailed(String)
    case manifestFailed(String)

    public var description: String {
        switch self {
        case .dryRun: return "Dry-run photos are not copied, so there is nothing to crop."
        case .noCopiedFile: return "That photo has no copied file in the run folder."
        case .unsafePath: return "The copied path is outside the run folder."
        case .missingFile: return "The copied file is no longer in the run folder."
        case .outsideRunFolder: return "Refused to touch a file outside the run folder."
        case .emptyCrop: return "That crop is empty."
        case .writeFailed(let detail): return "Couldn't save the crop. \(detail)"
        case .manifestFailed(let detail): return "Couldn't update the manifest. \(detail)"
        }
    }
}

public enum CopiedPhotoCropper {
    /// Folder every saved crop is written into, regardless of the source photo's bucket.
    /// Crops are Wave 2 keepers, so they land in T1Rescue and leave Wave 1 T1 alone.
    public static let destinationFolder = ReviewBucket.t1Rescue.destinationFolder
    public static let destinationBucket = ReviewBucket.t1Rescue

    /// Writes a new JPEG into the run's T1Rescue folder. The original copy stays in its current folder, and the SD card stays untouched.
    public static func save(
        jpegData: Data,
        from entry: ManifestEntry,
        runFolder: URL,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> ManifestEntry {
        if entry.dryRun { throw PhotoCropError.dryRun }
        if jpegData.isEmpty { throw PhotoCropError.emptyCrop }
        if entry.destinationRelativePath.isEmpty { throw PhotoCropError.noCopiedFile }
        guard RunFolderPaths.isSafeRelative(entry.destinationRelativePath) else {
            throw PhotoCropError.unsafePath
        }
        guard ReviewCatalog.isCopied(entry) else { throw PhotoCropError.noCopiedFile }

        guard let sourceURL = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: entry.destinationRelativePath) else {
            throw PhotoCropError.unsafePath
        }
        guard RunFolderPaths.isInside(sourceURL, root: runFolder) else {
            throw PhotoCropError.outsideRunFolder
        }
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw PhotoCropError.missingFile
        }

        let folder = destinationFolder
        guard RunFolderPaths.isSafeRelative(folder) else { throw PhotoCropError.unsafePath }
        guard let folderJoined = RunFolderPaths.joinedURL(runFolder: runFolder, relativePath: folder) else {
            throw PhotoCropError.unsafePath
        }
        do {
            try fileManager.createDirectory(at: folderJoined, withIntermediateDirectories: true)
        } catch {
            throw PhotoCropError.writeFailed(error.localizedDescription)
        }
        guard let folderURL = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: folder) else {
            throw PhotoCropError.unsafePath
        }
        guard RunFolderPaths.isInside(folderURL, root: runFolder) else {
            throw PhotoCropError.outsideRunFolder
        }
        let existing = (try? fileManager.contentsOfDirectory(atPath: folderURL.path)) ?? []
        let chosen = RunnerCrop.nextFilename(original: entry.copiedFilenameForCrop, used: Set(existing))
        let relative = folder + "/" + chosen
        guard let destinationURL = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: relative) else {
            throw PhotoCropError.unsafePath
        }
        guard RunFolderPaths.isInside(destinationURL, root: runFolder) else {
            throw PhotoCropError.outsideRunFolder
        }
        if fileManager.fileExists(atPath: destinationURL.path) {
            throw PhotoCropError.writeFailed("That crop name is already used.")
        }

        do {
            try jpegData.write(to: destinationURL, options: .atomic)
        } catch {
            throw PhotoCropError.writeFailed(error.localizedDescription)
        }

        let updated = croppedEntry(entry, filename: chosen, relativePath: relative, fileSize: Int64(jpegData.count), now: now)
        do {
            try appendManifestEntry(updated, runFolder: runFolder)
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            throw PhotoCropError.manifestFailed(error.localizedDescription)
        }
        return updated
    }

    static func croppedEntry(
        _ entry: ManifestEntry,
        filename: String,
        relativePath: String,
        fileSize: Int64,
        now: Date
    ) -> ManifestEntry {
        let key = PhotoKey(
            filename: filename,
            dateTimeOriginal: entry.dateTimeOriginal,
            fileSize: fileSize
        )
        return ManifestEntry(
            filename: filename,
            dateTimeOriginal: entry.dateTimeOriginal,
            fileSize: fileSize,
            key: key.value,
            sourceRelativePath: entry.sourceRelativePath,
            tier: Tier.t1Rescue.rawValue,
            destinationRelativePath: relativePath,
            grade: entry.grade,
            primaryReason: "",
            secondaryReasons: [],
            closenessToT3: entry.closenessToT3,
            exposureDirection: entry.exposureDirection,
            dryRun: false,
            processedAt: ISO8601DateFormatter().string(from: now)
        )
    }
}

private extension ManifestEntry {
    var copiedFilenameForCrop: String {
        (destinationRelativePath as NSString).lastPathComponent
    }
}
