import Foundation

/// A tappable group on the run screen. Rejects covers every Rejects subfolder.
public enum ReviewBucket: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case t1
    case t2
    case t3
    case rejects

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .t1: return "T1"
        case .t2: return "T2"
        case .t3: return "T3"
        case .rejects: return "Rejects"
        }
    }

    /// Folder a manual move writes into. Rejects land in `Rejects/Manual` so a tap does not pretend the frame failed a scoring gate.
    public var destinationFolder: String {
        switch self {
        case .t1: return DestinationLayout.folder(tier: .t1, reason: nil)
        case .t2: return DestinationLayout.folder(tier: .t2, reason: nil)
        case .t3: return DestinationLayout.folder(tier: .t3, reason: nil)
        case .rejects: return DestinationLayout.folder(tier: .reject, reason: .manual)
        }
    }

    public var tier: Tier {
        switch self {
        case .t1: return .t1
        case .t2: return .t2
        case .t3: return .t3
        case .rejects: return .reject
        }
    }
}

public struct TierCounts: Equatable, Sendable {
    public var t1: Int
    public var t2: Int
    public var t3: Int
    public var rejects: Int

    public init(t1: Int = 0, t2: Int = 0, t3: Int = 0, rejects: Int = 0) {
        self.t1 = t1
        self.t2 = t2
        self.t3 = t3
        self.rejects = rejects
    }

    public func count(in bucket: ReviewBucket) -> Int {
        switch bucket {
        case .t1: return t1
        case .t2: return t2
        case .t3: return t3
        case .rejects: return rejects
        }
    }
}

public struct ReviewPhoto: Equatable, Sendable, Identifiable {
    public var entry: ManifestEntry

    public init(entry: ManifestEntry) {
        self.entry = entry
    }

    public var id: String { entry.key }

    /// Name of the copied file in the run folder, including a collision suffix.
    public var copiedFilename: String {
        (entry.destinationRelativePath as NSString).lastPathComponent
    }

    public var gradePoints: Int {
        let rounded = Int(entry.grade.rounded())
        if rounded < 0 { return 0 }
        if rounded > 100 { return 100 }
        return rounded
    }

    /// Tier, or the reject reason recorded on the manifest.
    public var placeText: String {
        guard entry.tier == Tier.reject.rawValue else { return entry.tier }
        if let reason = RejectReason(rawValue: entry.primaryReason) {
            return "Reject · \(reason.folderName)"
        }
        let parts = entry.destinationRelativePath.split(separator: "/").map(String.init)
        if parts.count >= 2, parts[0].caseInsensitiveCompare("Rejects") == .orderedSame {
            return "Reject · \(parts[1])"
        }
        return "Reject"
    }
}

public enum ReviewCatalog {
    /// A real copy with a relative path inside the run folder. Dry-run rows are not reviewable.
    public static func isCopied(_ entry: ManifestEntry) -> Bool {
        !entry.dryRun
            && !entry.destinationRelativePath.isEmpty
            && RunFolderPaths.isSafeRelative(entry.destinationRelativePath)
    }

    public static func bucket(of entry: ManifestEntry) -> ReviewBucket? {
        guard isCopied(entry) else { return nil }
        let path = entry.destinationRelativePath
        if hasFolderPrefix(path, "T1") { return .t1 }
        if hasFolderPrefix(path, "T2") { return .t2 }
        if hasFolderPrefix(path, "T3") { return .t3 }
        if hasFolderPrefix(path, "Rejects") { return .rejects }
        switch entry.tier {
        case Tier.t1.rawValue: return .t1
        case Tier.t2.rawValue: return .t2
        case Tier.t3.rawValue: return .t3
        case Tier.reject.rawValue: return .rejects
        default: return nil
        }
    }

    public static func photos(in bucket: ReviewBucket, entries: [ManifestEntry]) -> [ReviewPhoto] {
        entries.compactMap { entry in
            guard self.bucket(of: entry) == bucket else { return nil }
            return ReviewPhoto(entry: entry)
        }
        .sorted { lhs, rhs in
            let order = lhs.copiedFilename.localizedStandardCompare(rhs.copiedFilename)
            if order == .orderedSame { return lhs.id < rhs.id }
            return order == .orderedAscending
        }
    }

    public static func indexLabel(position: Int, count: Int) -> String {
        guard count > 0 else { return "0 of 0" }
        let clamped = min(max(position, 0), count - 1)
        return "\(clamped + 1) of \(count)"
    }

    public static func counts(entries: [ManifestEntry]) -> TierCounts {
        var counts = TierCounts()
        for entry in entries {
            switch bucket(of: entry) {
            case .t1: counts.t1 += 1
            case .t2: counts.t2 += 1
            case .t3: counts.t3 += 1
            case .rejects: counts.rejects += 1
            case nil: break
            }
        }
        return counts
    }

    private static func hasFolderPrefix(_ path: String, _ folder: String) -> Bool {
        path.lowercased().hasPrefix(folder.lowercased() + "/")
    }
}

public enum RunFolderPaths {
    /// Relative paths only. `..`, absolute paths, and empty components are refused so a move cannot climb out of the run folder.
    public static func isSafeRelative(_ relative: String) -> Bool {
        if relative.isEmpty || relative.hasPrefix("/") || relative.hasPrefix("\\") { return false }
        if relative.contains("\\") || relative.contains(":") { return false }
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        if parts.isEmpty { return false }
        for part in parts {
            if part.isEmpty || part == "." || part == ".." { return false }
        }
        return true
    }

    /// Resolved file URL when `relativePath` stays inside `runFolder` after symlinks are resolved.
    public static func fileURL(runFolder: URL, relativePath: String) -> URL? {
        guard isSafeRelative(relativePath) else { return nil }
        let root = canonical(runFolder)
        var url = root
        for part in relativePath.split(separator: "/") {
            url.appendPathComponent(String(part))
        }
        let resolved = canonical(url)
        guard isInside(resolved, root: root) else { return nil }
        return resolved
    }

    public static func manifestURL(runFolder: URL) -> URL {
        runFolder
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent(DestinationLayout.manifestFileName)
    }

    static func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func isInside(_ url: URL, root: URL) -> Bool {
        let rootPath = stripTrailingSlash(canonical(root).path)
        let filePath = stripTrailingSlash(canonical(url).path)
        if filePath == rootPath { return false }
        return filePath.hasPrefix(rootPath + "/")
    }

    private static func stripTrailingSlash(_ path: String) -> String {
        guard path.count > 1, path.hasSuffix("/") else { return path }
        return String(path.dropLast())
    }
}

public enum PhotoMoveError: Error, Equatable, CustomStringConvertible {
    case dryRun
    case noCopiedFile
    case unsafePath
    case missingFile
    case outsideRunFolder
    case relocateFailed(String)
    case manifestFailed(String)

    public var description: String {
        switch self {
        case .dryRun: return "Dry-run photos are not copied, so there is nothing to move."
        case .noCopiedFile: return "That photo has no copied file in the run folder."
        case .unsafePath: return "The copied path is outside the run folder."
        case .missingFile: return "The copied file is no longer in the run folder."
        case .outsideRunFolder: return "Refused to touch a file outside the run folder."
        case .relocateFailed(let detail): return "Couldn't move the copied file. \(detail)"
        case .manifestFailed(let detail): return "Couldn't update the manifest. \(detail)"
        }
    }
}

public enum CopiedPhotoMover {
    /// Moves one copied JPEG from its current folder to `bucket` inside `runFolder`.
    /// The manifest's source path (the SD card) is never opened, deleted, or written.
    /// A photo already in the destination folder is left where it is.
    public static func relocate(
        entry: ManifestEntry,
        to bucket: ReviewBucket,
        runFolder: URL,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> ManifestEntry {
        if entry.dryRun { throw PhotoMoveError.dryRun }
        if entry.destinationRelativePath.isEmpty { throw PhotoMoveError.noCopiedFile }
        guard RunFolderPaths.isSafeRelative(entry.destinationRelativePath) else { throw PhotoMoveError.unsafePath }
        guard ReviewCatalog.isCopied(entry) else { throw PhotoMoveError.noCopiedFile }

        let folder = bucket.destinationFolder
        let currentFolder = (entry.destinationRelativePath as NSString).deletingLastPathComponent
        if currentFolder.caseInsensitiveCompare(folder) == .orderedSame {
            return entry
        }

        guard let sourceURL = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: entry.destinationRelativePath) else {
            throw PhotoMoveError.unsafePath
        }
        guard RunFolderPaths.isInside(sourceURL, root: runFolder) else {
            throw PhotoMoveError.outsideRunFolder
        }
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw PhotoMoveError.missingFile
        }

        guard let folderURL = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: folder) else {
            throw PhotoMoveError.unsafePath
        }
        let existing = (try? fileManager.contentsOfDirectory(atPath: folderURL.path)) ?? []
        let chosen = DestinationLayout.uniqueFilename(preferred: entry.filename, used: Set(existing))
        let relative = folder + "/" + chosen
        guard let destinationURL = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: relative) else {
            throw PhotoMoveError.unsafePath
        }
        guard RunFolderPaths.isInside(destinationURL, root: runFolder) else {
            throw PhotoMoveError.outsideRunFolder
        }

        do {
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
            try fileManager.moveItem(at: sourceURL, to: destinationURL)
        } catch {
            throw PhotoMoveError.relocateFailed(error.localizedDescription)
        }

        let updated = updatedEntry(entry, bucket: bucket, relativePath: relative, now: now)
        do {
            try appendManifest(updated, runFolder: runFolder)
        } catch {
            try? fileManager.moveItem(at: destinationURL, to: sourceURL)
            throw PhotoMoveError.manifestFailed(error.localizedDescription)
        }
        return updated
    }

    static func updatedEntry(_ entry: ManifestEntry, bucket: ReviewBucket, relativePath: String, now: Date) -> ManifestEntry {
        var copy = entry
        copy.tier = bucket.tier.rawValue
        copy.destinationRelativePath = relativePath
        copy.dryRun = false
        copy.processedAt = ISO8601DateFormatter().string(from: now)
        switch bucket {
        case .t1, .t2, .t3:
            copy.primaryReason = ""
            copy.secondaryReasons = []
        case .rejects:
            copy.primaryReason = RejectReason.manual.rawValue
            copy.secondaryReasons = []
        }
        return copy
    }

    private static func appendManifest(_ entry: ManifestEntry, runFolder: URL) throws {
        let appender = try LineAppender(creatingAt: RunFolderPaths.manifestURL(runFolder: runFolder))
        try appender.append(entry)
        try appender.close()
    }
}

public enum FilesLink {
    /// Files opens a folder when `file://` is replaced with `shareddocuments://`.
    public static func shareddocumentsURL(for fileURL: URL) -> URL? {
        let absolute = fileURL.absoluteString
        guard absolute.hasPrefix("file://") else { return nil }
        let swapped = "shareddocuments://" + absolute.dropFirst("file://".count)
        guard let url = URL(string: String(swapped)), url.scheme == "shareddocuments" else { return nil }
        return url
    }
}
