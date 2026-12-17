import Foundation

public struct PhotoKey: Equatable, Hashable, Sendable {
    public var filename: String
    public var dateTimeOriginal: String
    public var fileSize: Int64

    public init(filename: String, dateTimeOriginal: String, fileSize: Int64) {
        self.filename = filename
        self.dateTimeOriginal = dateTimeOriginal
        self.fileSize = fileSize
    }

    /// Filename alone repeats on a Sony a6400. The key always includes the EXIF date and the byte size.
    public var value: String {
        let name = filename.replacingOccurrences(of: "|", with: "_")
        let date = dateTimeOriginal.replacingOccurrences(of: "|", with: "_")
        return "\(name)|\(date)|\(fileSize)"
    }
}

public struct ManifestEntry: Codable, Equatable, Sendable {
    public var filename: String
    public var dateTimeOriginal: String
    public var fileSize: Int64
    public var key: String
    public var sourceRelativePath: String
    public var tier: String
    public var destinationRelativePath: String
    public var grade: Double
    public var primaryReason: String
    public var secondaryReasons: [String]
    public var closenessToT3: Double
    public var exposureDirection: String
    public var dryRun: Bool
    public var processedAt: String

    public init(
        filename: String,
        dateTimeOriginal: String,
        fileSize: Int64,
        key: String,
        sourceRelativePath: String,
        tier: String,
        destinationRelativePath: String,
        grade: Double,
        primaryReason: String,
        secondaryReasons: [String],
        closenessToT3: Double,
        exposureDirection: String,
        dryRun: Bool,
        processedAt: String
    ) {
        self.filename = filename
        self.dateTimeOriginal = dateTimeOriginal
        self.fileSize = fileSize
        self.key = key
        self.sourceRelativePath = sourceRelativePath
        self.tier = tier
        self.destinationRelativePath = destinationRelativePath
        self.grade = grade
        self.primaryReason = primaryReason
        self.secondaryReasons = secondaryReasons
        self.closenessToT3 = closenessToT3
        self.exposureDirection = exposureDirection
        self.dryRun = dryRun
        self.processedAt = processedAt
    }
}

public struct ManifestStore: Equatable, Sendable {
    public private(set) var latest: [String: ManifestEntry]

    public init(entriesInOrder: [ManifestEntry] = []) {
        var map: [String: ManifestEntry] = [:]
        for entry in entriesInOrder {
            map[entry.key] = entry
        }
        latest = map
    }

    public static func load(from url: URL) throws -> ManifestStore {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return ManifestStore()
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        let decoder = JSONDecoder()
        var entries: [ManifestEntry] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { continue }
            // A crash can leave a partial last line. Skip it and keep the rest.
            guard let entry = try? decoder.decode(ManifestEntry.self, from: data) else { continue }
            entries.append(entry)
        }
        return ManifestStore(entriesInOrder: entries)
    }

    /// Dry-run rows do not count as finished when a real copy run starts.
    public func shouldSkip(key: String, dryRun: Bool) -> Bool {
        guard let entry = latest[key] else { return false }
        if dryRun { return true }
        return !entry.dryRun
    }

    public mutating func upsert(_ entry: ManifestEntry) {
        latest[entry.key] = entry
    }

    public var entries: [ManifestEntry] {
        latest.values.sorted { lhs, rhs in
            if lhs.filename == rhs.filename { return lhs.key < rhs.key }
            return lhs.filename < rhs.filename
        }
    }
}

public final class LineAppender {
    private let handle: FileHandle
    private let lock = NSLock()
    private var closed = false

    public init(creatingAt url: URL, header: String? = nil) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let exists = manager.fileExists(atPath: url.path)
        if !exists {
            guard manager.createFile(atPath: url.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        if !exists, let header, !header.isEmpty {
            try writeUnlocked(header.hasSuffix("\n") ? header : header + "\n")
        }
    }

    public func append(_ line: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let text = line.hasSuffix("\n") ? line : line + "\n"
        try writeUnlocked(text)
    }

    public func append(_ entry: ManifestEntry) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(entry)
        guard var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")
        try append(line)
    }

    public func close() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        try handle.close()
    }

    deinit {
        if !closed { try? handle.close() }
    }

    private func writeUnlocked(_ text: String) throws {
        try handle.write(contentsOf: Data(text.utf8))
        try handle.synchronize()
    }
}
