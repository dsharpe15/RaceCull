import Foundation

public enum FieldCleanupScope: String, Equatable, Sendable {
    case rejects
    case productionCopies
}

public struct FieldCleanupFile: Equatable, Sendable {
    public var relativePath: String
    public var byteCount: Int64

    public init(relativePath: String, byteCount: Int64) {
        self.relativePath = relativePath
        self.byteCount = byteCount
    }
}

public struct FieldCleanupPlan: Equatable, Sendable {
    public var scope: FieldCleanupScope
    public var files: [FieldCleanupFile]
    public var message: String

    public init(scope: FieldCleanupScope, files: [FieldCleanupFile], message: String) {
        self.scope = scope
        self.files = files
        self.message = message
    }

    public var fileCount: Int { files.count }

    public var byteCount: Int64 {
        files.reduce(0) { $0 + $1.byteCount }
    }
}

public struct FieldCopyCounts: Equatable, Sendable {
    public var rejects: Int
    public var rejectBytes: Int64
    public var production: Int
    public var productionBytes: Int64

    public init(rejects: Int = 0, rejectBytes: Int64 = 0, production: Int = 0, productionBytes: Int64 = 0) {
        self.rejects = rejects
        self.rejectBytes = rejectBytes
        self.production = production
        self.productionBytes = productionBytes
    }
}

public struct FieldCleanupResult: Equatable, Sendable {
    public var deletedCount: Int
    public var freedBytes: Int64
    public var failedCount: Int
    public var manifestReset: Bool

    public init(deletedCount: Int, freedBytes: Int64, failedCount: Int, manifestReset: Bool) {
        self.deletedCount = deletedCount
        self.freedBytes = freedBytes
        self.failedCount = failedCount
        self.manifestReset = manifestReset
    }
}

public enum FieldCleanupError: Error, Equatable, CustomStringConvertible {
    case outsideRunFolder
    case manifestFailed(String)

    public var description: String {
        switch self {
        case .outsideRunFolder:
            return "Refused to touch a file outside the run folder."
        case .manifestFailed(let detail):
            return "Couldn't update the manifest. \(detail)"
        }
    }
}

public enum ProductionCleaner {
    /// Top-level folders a run is allowed to remove JPEGs from. `logs/` is never one of them.
    public static let productionFolders = DestinationLayout.reviewFolders

    public static func formatBytes(_ bytes: Int64) -> String {
        let value = max(0, bytes)
        let gigabyte = 1024.0 * 1024.0 * 1024.0
        let megabyte = 1024.0 * 1024.0
        let asDouble = Double(value)
        if asDouble >= gigabyte {
            return String(format: "%.2f GB", asDouble / gigabyte)
        }
        return String(format: "%.1f MB", asDouble / megabyte)
    }

    public static func confirmation(scope: FieldCleanupScope, fileCount: Int, byteCount: Int64) -> String {
        let noun = fileCount == 1 ? "file" : "files"
        let size = formatBytes(byteCount)
        switch scope {
        case .rejects:
            return "Clear \(fileCount) \(noun) (\(size) freed). Your SD card is untouched."
        case .productionCopies:
            return "Delete \(fileCount) \(noun) (\(size) freed). Your SD card is untouched."
        }
    }

    public static func counts(runFolder: URL, fileManager: FileManager = .default) -> FieldCopyCounts {
        let files = scan(scope: .productionCopies, runFolder: runFolder, fileManager: fileManager)
        var counts = FieldCopyCounts()
        for file in files {
            counts.production += 1
            counts.productionBytes += file.byteCount
            if isRejectPath(file.relativePath) {
                counts.rejects += 1
                counts.rejectBytes += file.byteCount
            }
        }
        return counts
    }

    public static func plan(scope: FieldCleanupScope, runFolder: URL, fileManager: FileManager = .default) -> FieldCleanupPlan {
        let files = scan(scope: scope, runFolder: runFolder, fileManager: fileManager)
        let bytes = files.reduce(Int64(0)) { $0 + $1.byteCount }
        return FieldCleanupPlan(
            scope: scope,
            files: files,
            message: confirmation(scope: scope, fileCount: files.count, byteCount: bytes)
        )
    }

    /// Deletes only JPEGs the plan listed, and only after each path is checked again.
    /// Symlinks are never followed. The manifest's source path (the SD card) is never opened.
    /// Clear Rejects appends `copy_deleted` and leaves T1/T1Rescue/T2/T3 and `logs/` in place.
    /// Delete Production Copies, when every listed file is removed, archives the active logs
    /// so the next race does not skip files.
    public static func perform(
        _ plan: FieldCleanupPlan,
        runFolder: URL,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> FieldCleanupResult {
        try preflight(runFolder: runFolder, fileManager: fileManager)
        var deletedCount = 0
        var freedBytes: Int64 = 0
        var failedCount = 0
        var deletedPaths: [String] = []
        for file in plan.files {
            do {
                if let removed = try deleteJPEG(relativePath: file.relativePath, scope: plan.scope, runFolder: runFolder, fileManager: fileManager) {
                    deletedCount += 1
                    freedBytes += removed
                    deletedPaths.append(file.relativePath)
                }
            } catch {
                failedCount += 1
            }
        }

        var manifestReset = false
        switch plan.scope {
        case .rejects:
            if !deletedPaths.isEmpty {
                do {
                    try markDeleted(paths: deletedPaths, runFolder: runFolder, now: now, fileManager: fileManager)
                } catch let error as FieldCleanupError {
                    throw error
                } catch {
                    throw FieldCleanupError.manifestFailed(error.localizedDescription)
                }
            }
        case .productionCopies:
            if failedCount == 0, !plan.files.isEmpty {
                do {
                    try resetActiveLogs(runFolder: runFolder, now: now, fileManager: fileManager)
                    manifestReset = true
                } catch let error as FieldCleanupError {
                    throw error
                } catch {
                    throw FieldCleanupError.manifestFailed(error.localizedDescription)
                }
            }
        }
        return FieldCleanupResult(
            deletedCount: deletedCount,
            freedBytes: freedBytes,
            failedCount: failedCount,
            manifestReset: manifestReset
        )
    }

    static func archiveStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmssSSS"
        return formatter.string(from: date)
    }

    private static let archivedLogNames = [
        DestinationLayout.manifestFileName,
        DestinationLayout.csvFileName,
        DestinationLayout.summaryFileName,
        DestinationLayout.usedConfigFileName
    ]

    private static func scan(scope: FieldCleanupScope, runFolder: URL, fileManager: FileManager) -> [FieldCleanupFile] {
        let roots = scope == .rejects ? ["Rejects"] : productionFolders
        var files: [FieldCleanupFile] = []
        for folder in roots {
            guard let directory = RunFolderPaths.joinedURL(runFolder: runFolder, relativePath: folder) else { continue }
            if isSymbolicLink(directory, fileManager: fileManager) { continue }
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            guard RunFolderPaths.isInside(directory, root: runFolder) else { continue }
            walk(directory: directory, relative: folder, runFolder: runFolder, depth: 0, scope: scope, fileManager: fileManager, into: &files)
        }
        files.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        return files
    }

    private static func walk(
        directory: URL,
        relative: String,
        runFolder: URL,
        depth: Int,
        scope: FieldCleanupScope,
        fileManager: FileManager,
        into files: inout [FieldCleanupFile]
    ) {
        if depth > 12 { return }
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where !name.hasPrefix(".") {
            let relativePath = relative + "/" + name
            guard RunFolderPaths.isSafeRelative(relativePath) else { continue }
            guard let joined = RunFolderPaths.joinedURL(runFolder: runFolder, relativePath: relativePath) else { continue }
            if isSymbolicLink(joined, fileManager: fileManager) { continue }
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: joined.path, isDirectory: &isDirectory) else { continue }
            guard RunFolderPaths.isInside(joined, root: runFolder) else { continue }
            if isDirectory.boolValue {
                walk(
                    directory: joined,
                    relative: relativePath,
                    runFolder: runFolder,
                    depth: depth + 1,
                    scope: scope,
                    fileManager: fileManager,
                    into: &files
                )
                continue
            }
            guard DestinationLayout.isJPEG(filename: name) else { continue }
            guard pathMatches(relativePath, scope: scope) else { continue }
            guard let resolved = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: relativePath) else { continue }
            guard RunFolderPaths.isInside(resolved, root: runFolder) else { continue }
            files.append(FieldCleanupFile(relativePath: relativePath, byteCount: byteCount(of: joined, fileManager: fileManager)))
        }
    }

    /// Freed byte count when a regular JPEG inside the run folder was removed.
    /// Nil when the file was already gone. Throws when the path is a symlink, a directory, or outside the run folder.
    private static func deleteJPEG(
        relativePath: String,
        scope: FieldCleanupScope,
        runFolder: URL,
        fileManager: FileManager
    ) throws -> Int64? {
        guard pathMatches(relativePath, scope: scope) else { throw FieldCleanupError.outsideRunFolder }
        guard let joined = RunFolderPaths.joinedURL(runFolder: runFolder, relativePath: relativePath) else {
            throw FieldCleanupError.outsideRunFolder
        }
        if isSymbolicLink(joined, fileManager: fileManager) { throw FieldCleanupError.outsideRunFolder }
        guard let resolved = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: relativePath) else {
            throw FieldCleanupError.outsideRunFolder
        }
        guard RunFolderPaths.isInside(joined, root: runFolder), RunFolderPaths.isInside(resolved, root: runFolder) else {
            throw FieldCleanupError.outsideRunFolder
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: joined.path, isDirectory: &isDirectory) else {
            return nil
        }
        guard !isDirectory.boolValue else { throw FieldCleanupError.outsideRunFolder }
        guard DestinationLayout.isJPEG(filename: joined.lastPathComponent) else { throw FieldCleanupError.outsideRunFolder }
        if isSymbolicLink(joined, fileManager: fileManager) { throw FieldCleanupError.outsideRunFolder }
        let bytes = byteCount(of: joined, fileManager: fileManager)
        try fileManager.removeItem(at: joined)
        return bytes
    }

    private static func markDeleted(paths: [String], runFolder: URL, now: Date, fileManager: FileManager) throws {
        let manifestURL = RunFolderPaths.manifestURL(runFolder: runFolder)
        if isSymbolicLink(manifestURL, fileManager: fileManager) { throw FieldCleanupError.outsideRunFolder }
        if fileManager.fileExists(atPath: manifestURL.path) {
            guard RunFolderPaths.isInside(manifestURL, root: runFolder) else { throw FieldCleanupError.outsideRunFolder }
        }
        let store = try ManifestStore.load(from: manifestURL)
        let wanted = Set(paths.map { $0.lowercased() })
        let updates = store.entries.compactMap { entry -> ManifestEntry? in
            let path = entry.destinationRelativePath
            guard !path.isEmpty, wanted.contains(path.lowercased()) else { return nil }
            guard isRejectPath(path) else { return nil }
            return CopiedPhotoDeleter.deletedEntry(entry, now: now)
        }
        guard !updates.isEmpty else { return }
        let appender = try LineAppender(creatingAt: manifestURL)
        for update in updates {
            try appender.append(update)
        }
        try appender.close()
    }

    private static func resetActiveLogs(runFolder: URL, now: Date, fileManager: FileManager) throws {
        let logs = runFolder.appendingPathComponent("logs", isDirectory: true)
        if isSymbolicLink(logs, fileManager: fileManager) { throw FieldCleanupError.outsideRunFolder }
        guard fileManager.fileExists(atPath: logs.path) else { return }
        guard RunFolderPaths.isInside(logs, root: runFolder) else { throw FieldCleanupError.outsideRunFolder }

        let stamp = archiveStamp(now)
        let archive = logs
            .appendingPathComponent("archive", isDirectory: true)
            .appendingPathComponent(stamp, isDirectory: true)
        guard RunFolderPaths.isInside(archive, root: runFolder) else { throw FieldCleanupError.outsideRunFolder }

        let present = archivedLogNames.filter { name in
            let url = logs.appendingPathComponent(name)
            if isSymbolicLink(url, fileManager: fileManager) { return false }
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
        guard !present.isEmpty else { return }
        try fileManager.createDirectory(at: archive, withIntermediateDirectories: true)
        for name in present {
            let source = logs.appendingPathComponent(name)
            let destination = archive.appendingPathComponent(name)
            guard RunFolderPaths.isInside(source, root: runFolder), RunFolderPaths.isInside(destination, root: runFolder) else {
                throw FieldCleanupError.outsideRunFolder
            }
            if isSymbolicLink(source, fileManager: fileManager) { throw FieldCleanupError.outsideRunFolder }
            try fileManager.moveItem(at: source, to: destination)
        }
    }

    private static func preflight(runFolder: URL, fileManager: FileManager) throws {
        let logs = runFolder.appendingPathComponent("logs", isDirectory: true)
        if isSymbolicLink(logs, fileManager: fileManager) { throw FieldCleanupError.outsideRunFolder }
        if fileManager.fileExists(atPath: logs.path) {
            guard RunFolderPaths.isInside(logs, root: runFolder) else { throw FieldCleanupError.outsideRunFolder }
        }
        let manifest = RunFolderPaths.manifestURL(runFolder: runFolder)
        if isSymbolicLink(manifest, fileManager: fileManager) { throw FieldCleanupError.outsideRunFolder }
        if fileManager.fileExists(atPath: manifest.path) {
            guard RunFolderPaths.isInside(manifest, root: runFolder) else { throw FieldCleanupError.outsideRunFolder }
        }
    }

    private static func pathMatches(_ relativePath: String, scope: FieldCleanupScope) -> Bool {
        switch scope {
        case .rejects:
            return isRejectPath(relativePath)
        case .productionCopies:
            return isProductionPath(relativePath)
        }
    }

    private static func isRejectPath(_ relativePath: String) -> Bool {
        relativePath.lowercased().hasPrefix("rejects/")
    }

    private static func isProductionPath(_ relativePath: String) -> Bool {
        let lower = relativePath.lowercased()
        return lower.hasPrefix("t1/")
            || lower.hasPrefix("t1rescue/")
            || lower.hasPrefix("t2/")
            || lower.hasPrefix("t3/")
            || lower.hasPrefix("rejects/")
    }

    private static func isSymbolicLink(_ url: URL, fileManager: FileManager) -> Bool {
        (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private static func byteCount(of url: URL, fileManager: FileManager) -> Int64 {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attributes[.size] else { return 0 }
        if let number = size as? NSNumber { return number.int64Value }
        if let int = size as? Int { return Int64(int) }
        if let int64 = size as? Int64 { return int64 }
        if let uint = size as? UInt64 { return Int64(uint) }
        return 0
    }
}
