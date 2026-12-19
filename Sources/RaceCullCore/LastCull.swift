import Foundation

/// The last real cull, remembered so the Run screen can open it again after a relaunch.
/// The open folder is what the tiles show. The bound source is the card those photos came from.
public struct LastCullRecord: Codable, Equatable, Sendable {
    public var hasOpenCull: Bool
    public var openRaceName: String
    public var openCardFolderName: String
    public var openCardNumber: Int?
    public var openIsLegacy: Bool
    public var openRelativeFolder: String
    public var usesDefaultDestination: Bool
    public var boundUsesDefaultDestination: Bool

    public var boundSourcePath: String
    public var boundSourceLabel: String
    public var boundRaceName: String
    public var boundRelativeFolder: String
    public var boundCardFolderName: String
    public var boundCardNumber: Int?
    public var boundIsLegacy: Bool

    public init(
        hasOpenCull: Bool,
        openRaceName: String,
        openCardFolderName: String,
        openCardNumber: Int?,
        openIsLegacy: Bool,
        openRelativeFolder: String,
        usesDefaultDestination: Bool,
        boundUsesDefaultDestination: Bool,
        boundSourcePath: String,
        boundSourceLabel: String,
        boundRaceName: String,
        boundRelativeFolder: String,
        boundCardFolderName: String,
        boundCardNumber: Int?,
        boundIsLegacy: Bool
    ) {
        self.hasOpenCull = hasOpenCull
        self.openRaceName = openRaceName
        self.openCardFolderName = openCardFolderName
        self.openCardNumber = openCardNumber
        self.openIsLegacy = openIsLegacy
        self.openRelativeFolder = openRelativeFolder
        self.usesDefaultDestination = usesDefaultDestination
        self.boundUsesDefaultDestination = boundUsesDefaultDestination
        self.boundSourcePath = boundSourcePath
        self.boundSourceLabel = boundSourceLabel
        self.boundRaceName = boundRaceName
        self.boundRelativeFolder = boundRelativeFolder
        self.boundCardFolderName = boundCardFolderName
        self.boundCardNumber = boundCardNumber
        self.boundIsLegacy = boundIsLegacy
    }

    public static let empty = LastCullRecord(
        hasOpenCull: false,
        openRaceName: "",
        openCardFolderName: "",
        openCardNumber: nil,
        openIsLegacy: false,
        openRelativeFolder: "",
        usesDefaultDestination: true,
        boundUsesDefaultDestination: true,
        boundSourcePath: "",
        boundSourceLabel: "",
        boundRaceName: "",
        boundRelativeFolder: "",
        boundCardFolderName: "",
        boundCardNumber: nil,
        boundIsLegacy: false
    )

    /// Race and card, for the line above the tiles. “Philadelphia Marathon · Card 2”.
    public var showingTitle: String {
        let race = openRaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let card = openCardFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !race.isEmpty, !card.isEmpty { return "\(race) · \(card)" }
        if !race.isEmpty { return race }
        if !card.isEmpty { return card }
        return "Last cull"
    }
}

public enum LastCullStore {
    public static let fileName = "last-cull.json"

    public static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    public static func save(_ record: LastCullRecord, directory: URL, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(record)
        try data.write(to: fileURL(in: directory), options: .atomic)
    }

    public static func load(directory: URL, fileManager: FileManager = .default) -> LastCullRecord? {
        let url = fileURL(in: directory)
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(LastCullRecord.self, from: data)
    }

    public static func clear(directory: URL, fileManager: FileManager = .default) throws {
        let url = fileURL(in: directory)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }
}

public struct RestoredCull: Equatable, Sendable {
    public var counts: TierCounts
    public var photos: [ReviewBucket: [ReviewPhoto]]
    public var hasCopies: Bool

    public init(counts: TierCounts, photos: [ReviewBucket: [ReviewPhoto]], hasCopies: Bool) {
        self.counts = counts
        self.photos = photos
        self.hasCopies = hasCopies
    }

    public static let empty = RestoredCull(counts: TierCounts(), photos: [:], hasCopies: false)
}

public enum CullRestore {
    /// Manifest rows whose copied JPEG is still in this folder. Dry-run rows and deleted copies are left out.
    public static func load(runFolder: URL, fileManager: FileManager = .default) -> RestoredCull {
        let manifestURL = RunFolderPaths.manifestURL(runFolder: runFolder)
        let store = (try? ManifestStore.load(from: manifestURL)) ?? ManifestStore()
        let visible = store.entries.filter { entry in
            fileStillThere(entry, runFolder: runFolder, fileManager: fileManager)
        }
        var photos: [ReviewBucket: [ReviewPhoto]] = [:]
        for bucket in ReviewBucket.allCases {
            photos[bucket] = ReviewCatalog.photos(in: bucket, entries: visible)
        }
        let counts = ReviewCatalog.counts(entries: visible)
        let hasCopies = counts.t1 + counts.t2 + counts.t3 + counts.rejects > 0
        return RestoredCull(counts: counts, photos: photos, hasCopies: hasCopies)
    }

    private static func fileStillThere(_ entry: ManifestEntry, runFolder: URL, fileManager: FileManager) -> Bool {
        guard ReviewCatalog.isCopied(entry) else { return false }
        guard let url = RunFolderPaths.fileURL(runFolder: runFolder, relativePath: entry.destinationRelativePath) else {
            return false
        }
        if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil { return false }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return false
        }
        return true
    }
}

public struct OpenableCard: Equatable, Sendable, Identifiable {
    public var name: String
    public var number: Int?
    public var isLegacy: Bool
    public var relativeFolder: String
    public var counts: TierCounts

    public init(name: String, number: Int?, isLegacy: Bool, relativeFolder: String, counts: TierCounts) {
        self.name = name
        self.number = number
        self.isLegacy = isLegacy
        self.relativeFolder = relativeFolder
        self.counts = counts
    }

    public var id: String { relativeFolder.isEmpty ? "root" : relativeFolder }
}

public struct ReconciledCull: Equatable, Sendable {
    public var record: LastCullRecord
    public var folder: URL?

    public init(record: LastCullRecord, folder: URL?) {
        self.record = record
        self.folder = folder
    }
}

public enum LastCullLibrary {
    public static func openableCards(
        in raceFolder: URL,
        destinationRoot: URL,
        fileManager: FileManager = .default
    ) -> [OpenableCard] {
        CardFolders.list(in: raceFolder, fileManager: fileManager).compactMap { info in
            let restored = CullRestore.load(runFolder: info.url, fileManager: fileManager)
            guard restored.hasCopies else { return nil }
            guard let relative = CullPaths.relativePath(from: destinationRoot, to: info.url) else { return nil }
            return OpenableCard(
                name: info.name,
                number: info.number,
                isLegacy: info.isLegacy,
                relativeFolder: relative,
                counts: restored.counts
            )
        }
    }

    /// Highest card number that still has copies. This is the cull a relaunch opens when the saved one is gone.
    public static func latestOpenable(
        in raceFolder: URL,
        destinationRoot: URL,
        fileManager: FileManager = .default
    ) -> OpenableCard? {
        openableCards(in: raceFolder, destinationRoot: destinationRoot, fileManager: fileManager).max { lhs, rhs in
            rank(lhs) < rank(rhs)
        }
    }

    /// Drops a wiped or deleted open folder. If another card of that race still has copies, that card becomes the open one.
    /// The source binding stays while its folder is still on disk, so the same card can be continued.
    public static func reconcile(
        record: LastCullRecord,
        destinationRoot: URL,
        boundRoot: URL? = nil,
        fileManager: FileManager = .default
    ) -> ReconciledCull {
        var record = record
        record = clearedBindingIfFolderGone(
            record,
            boundRoot: boundRoot ?? destinationRoot,
            fileManager: fileManager
        )

        guard record.hasOpenCull,
              let openURL = CullPaths.resolve(root: destinationRoot, relativeFolder: record.openRelativeFolder) else {
            record.hasOpenCull = false
            return ReconciledCull(record: record, folder: nil)
        }

        let openExists = CardFolders.isRealDirectory(openURL, fileManager: fileManager)
        if openExists, CullRestore.load(runFolder: openURL, fileManager: fileManager).hasCopies {
            return ReconciledCull(record: record, folder: openURL)
        }

        let raceFolder = raceFolder(forOpenURL: openURL, record: record)
        if CardFolders.isRealDirectory(raceFolder, fileManager: fileManager),
           let latest = latestOpenable(in: raceFolder, destinationRoot: destinationRoot, fileManager: fileManager),
           let folder = CullPaths.resolve(root: destinationRoot, relativeFolder: latest.relativeFolder) {
            record.hasOpenCull = true
            record.openCardFolderName = latest.name
            record.openCardNumber = latest.isLegacy ? nil : latest.number
            record.openIsLegacy = latest.isLegacy
            record.openRelativeFolder = latest.relativeFolder
            return ReconciledCull(record: record, folder: folder)
        }

        record.hasOpenCull = false
        record.openCardFolderName = ""
        record.openCardNumber = nil
        record.openIsLegacy = false
        record.openRelativeFolder = ""
        return ReconciledCull(record: record, folder: nil)
    }

    /// Opens the newest card that still has copies when nothing is currently open.
    /// A saved source binding is left as it is, so a new card still has to be confirmed.
    /// Returns nil when this race has nothing left to show, or when a cull is already open.
    public static func recordOpeningLatest(
        raceName: String,
        destinationRoot: URL,
        usesDefaultDestination: Bool,
        existing: LastCullRecord = .empty,
        fileManager: FileManager = .default
    ) -> LastCullRecord? {
        if existing.hasOpenCull { return nil }
        let raceFolder = DestinationLayout.runFolder(in: destinationRoot, eventName: raceName)
        guard let latest = latestOpenable(in: raceFolder, destinationRoot: destinationRoot, fileManager: fileManager) else {
            return nil
        }
        var record = existing
        let named = DestinationLayout.eventFolderName(raceName) != nil
        record.hasOpenCull = true
        record.openRaceName = named ? raceName : ""
        record.openCardFolderName = named ? latest.name : ""
        record.openCardNumber = (named && !latest.isLegacy) ? latest.number : nil
        record.openIsLegacy = latest.isLegacy || !named
        record.openRelativeFolder = latest.relativeFolder
        record.usesDefaultDestination = usesDefaultDestination
        return record
    }

    /// After Clear Rejects or Delete Production Copies, keep the record only while this folder still has copies to open.
    /// A full wipe returns nil for the open cull; the caller still reconciles so a sibling card can take over.
    public static func stillOpenAfterCleanup(runFolder: URL, fileManager: FileManager = .default) -> Bool {
        CullRestore.load(runFolder: runFolder, fileManager: fileManager).hasCopies
    }

    private static func raceFolder(forOpenURL openURL: URL, record: LastCullRecord) -> URL {
        if record.openCardNumber != nil && !record.openIsLegacy {
            return openURL.deletingLastPathComponent()
        }
        return openURL
    }

    private static func clearedBindingIfFolderGone(
        _ record: LastCullRecord,
        boundRoot: URL,
        fileManager: FileManager
    ) -> LastCullRecord {
        guard !record.boundSourcePath.isEmpty || !record.boundRelativeFolder.isEmpty else { return record }
        guard let bound = CullPaths.resolve(root: boundRoot, relativeFolder: record.boundRelativeFolder) else {
            return record
        }
        if CardFolders.isRealDirectory(bound, fileManager: fileManager) { return record }
        var record = record
        record.boundSourcePath = ""
        record.boundSourceLabel = ""
        record.boundRaceName = ""
        record.boundRelativeFolder = ""
        record.boundCardFolderName = ""
        record.boundCardNumber = nil
        record.boundIsLegacy = false
        return record
    }

    private static func rank(_ card: OpenableCard) -> Int {
        card.number ?? 0
    }
}
