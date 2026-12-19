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
    public var urls: [ReviewBucket: [URL]]
    public var hasCopies: Bool

    public init(
        counts: TierCounts,
        photos: [ReviewBucket: [ReviewPhoto]],
        urls: [ReviewBucket: [URL]] = [:],
        hasCopies: Bool
    ) {
        self.counts = counts
        self.photos = photos
        self.urls = urls
        self.hasCopies = hasCopies
    }

    public static let empty = RestoredCull(counts: TierCounts(), photos: [:], urls: [:], hasCopies: false)
}

/// Copied JPEGs still sitting in T1, T2, T3, and Rejects. Built with one directory walk.
public enum CopiedJPEGIndex {
    public static let productionFolders = ["T1", "T2", "T3", "Rejects"]

    /// Lowercased relative paths of regular JPEG files. Symlinks are skipped.
    public static func relativePaths(runFolder: URL, fileManager: FileManager = .default) -> Set<String> {
        var found = Set<String>()
        let names = (try? fileManager.contentsOfDirectory(atPath: runFolder.path)) ?? []
        for folder in productionFolders {
            guard let match = names.first(where: { $0.caseInsensitiveCompare(folder) == .orderedSame }) else { continue }
            let directory = runFolder.appendingPathComponent(match, isDirectory: true)
            if isSymbolicLink(directory, fileManager: fileManager) { continue }
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                continue
            }
            walk(
                directory: directory,
                relative: match,
                depth: 0,
                fileManager: fileManager,
                into: &found
            )
        }
        return found
    }

    public static func contains(_ relativePath: String, in paths: Set<String>) -> Bool {
        paths.contains(relativePath.lowercased())
    }

    private static func walk(
        directory: URL,
        relative: String,
        depth: Int,
        fileManager: FileManager,
        into found: inout Set<String>
    ) {
        if depth > 12 { return }
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where !name.hasPrefix(".") {
            let relativePath = relative + "/" + name
            guard RunFolderPaths.isSafeRelative(relativePath) else { continue }
            let joined = directory.appendingPathComponent(name)
            if isSymbolicLink(joined, fileManager: fileManager) { continue }
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: joined.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                walk(
                    directory: joined,
                    relative: relativePath,
                    depth: depth + 1,
                    fileManager: fileManager,
                    into: &found
                )
                continue
            }
            guard DestinationLayout.isJPEG(filename: name) else { continue }
            found.insert(relativePath.lowercased())
        }
    }

    private static func isSymbolicLink(_ url: URL, fileManager: FileManager) -> Bool {
        (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}

public enum CullRestore {
    /// Manifest rows whose copied JPEG is still in this folder. Dry-run rows and deleted copies are left out.
    /// Folder contents are listed once, so a few thousand copies do not each hit the disk.
    public static func load(runFolder: URL, fileManager: FileManager = .default) -> RestoredCull {
        let manifestURL = RunFolderPaths.manifestURL(runFolder: runFolder)
        let store = (try? ManifestStore.load(from: manifestURL)) ?? ManifestStore()
        let present = CopiedJPEGIndex.relativePaths(runFolder: runFolder, fileManager: fileManager)
        let visible = store.entries.filter { entry in
            ReviewCatalog.isCopied(entry) && CopiedJPEGIndex.contains(entry.destinationRelativePath, in: present)
        }
        var photos: [ReviewBucket: [ReviewPhoto]] = [:]
        var urls: [ReviewBucket: [URL]] = [:]
        for bucket in ReviewBucket.allCases {
            let grouped = ReviewCatalog.photos(in: bucket, entries: visible)
            photos[bucket] = grouped
            urls[bucket] = grouped.compactMap { photo in
                let path = photo.entry.destinationRelativePath
                guard RunFolderPaths.isSafeRelative(path) else { return nil }
                var url = runFolder
                for part in path.split(separator: "/") {
                    url.appendPathComponent(String(part))
                }
                return url
            }
        }
        let counts = ReviewCatalog.counts(entries: visible)
        let hasCopies = counts.t1 + counts.t2 + counts.t3 + counts.rejects > 0
        return RestoredCull(counts: counts, photos: photos, urls: urls, hasCopies: hasCopies)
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

/// Everything the Run screen needs after one background pass over the last cull.
public struct OpenCullSnapshot: Equatable, Sendable {
    public var record: LastCullRecord
    public var folder: URL?
    public var restored: RestoredCull
    public var cards: [OpenableCard]
    public var catalogs: [String: RestoredCull]
    public var fieldCounts: FieldCopyCounts
    public var shouldClearStore: Bool

    public init(
        record: LastCullRecord,
        folder: URL?,
        restored: RestoredCull,
        cards: [OpenableCard],
        catalogs: [String: RestoredCull],
        fieldCounts: FieldCopyCounts,
        shouldClearStore: Bool
    ) {
        self.record = record
        self.folder = folder
        self.restored = restored
        self.cards = cards
        self.catalogs = catalogs
        self.fieldCounts = fieldCounts
        self.shouldClearStore = shouldClearStore
    }

    public static let empty = OpenCullSnapshot(
        record: .empty,
        folder: nil,
        restored: .empty,
        cards: [],
        catalogs: [:],
        fieldCounts: FieldCopyCounts(),
        shouldClearStore: true
    )
}

public enum LastCullLibrary {
    public static func openableCards(
        in raceFolder: URL,
        destinationRoot: URL,
        fileManager: FileManager = .default
    ) -> [OpenableCard] {
        openableCards(
            in: raceFolder,
            destinationRoot: destinationRoot,
            fileManager: fileManager,
            restored: { CullRestore.load(runFolder: $0, fileManager: fileManager) }
        )
    }

    /// Highest card number that still has copies. This is the cull a relaunch opens when the saved one is gone.
    public static func latestOpenable(
        in raceFolder: URL,
        destinationRoot: URL,
        fileManager: FileManager = .default
    ) -> OpenableCard? {
        latestOpenable(
            in: raceFolder,
            destinationRoot: destinationRoot,
            fileManager: fileManager,
            restored: { CullRestore.load(runFolder: $0, fileManager: fileManager) }
        )
    }

    /// Drops a wiped or deleted open folder. If another card of that race still has copies, that card becomes the open one.
    /// The source binding stays while its folder is still on disk, so the same card can be continued.
    public static func reconcile(
        record: LastCullRecord,
        destinationRoot: URL,
        boundRoot: URL? = nil,
        fileManager: FileManager = .default
    ) -> ReconciledCull {
        reconcile(
            record: record,
            destinationRoot: destinationRoot,
            boundRoot: boundRoot,
            fileManager: fileManager,
            restored: { CullRestore.load(runFolder: $0, fileManager: fileManager) }
        )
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
        recordOpeningLatest(
            raceName: raceName,
            destinationRoot: destinationRoot,
            usesDefaultDestination: usesDefaultDestination,
            existing: existing,
            fileManager: fileManager,
            restored: { CullRestore.load(runFolder: $0, fileManager: fileManager) }
        )
    }

    private static func openableCards(
        in raceFolder: URL,
        destinationRoot: URL,
        fileManager: FileManager,
        restored: (URL) -> RestoredCull
    ) -> [OpenableCard] {
        CardFolders.list(in: raceFolder, fileManager: fileManager).compactMap { info in
            let loaded = restored(info.url)
            guard loaded.hasCopies else { return nil }
            guard let relative = CullPaths.relativePath(from: destinationRoot, to: info.url) else { return nil }
            return OpenableCard(
                name: info.name,
                number: info.number,
                isLegacy: info.isLegacy,
                relativeFolder: relative,
                counts: loaded.counts
            )
        }
    }

    private static func latestOpenable(
        in raceFolder: URL,
        destinationRoot: URL,
        fileManager: FileManager,
        restored: (URL) -> RestoredCull
    ) -> OpenableCard? {
        openableCards(
            in: raceFolder,
            destinationRoot: destinationRoot,
            fileManager: fileManager,
            restored: restored
        ).max { lhs, rhs in
            rank(lhs) < rank(rhs)
        }
    }

    private static func reconcile(
        record: LastCullRecord,
        destinationRoot: URL,
        boundRoot: URL?,
        fileManager: FileManager,
        restored: (URL) -> RestoredCull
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
        if openExists, restored(openURL).hasCopies {
            return ReconciledCull(record: record, folder: openURL)
        }

        let raceFolder = raceFolder(forOpenURL: openURL, record: record)
        if CardFolders.isRealDirectory(raceFolder, fileManager: fileManager),
           let latest = latestOpenable(
               in: raceFolder,
               destinationRoot: destinationRoot,
               fileManager: fileManager,
               restored: restored
           ),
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

    private static func recordOpeningLatest(
        raceName: String,
        destinationRoot: URL,
        usesDefaultDestination: Bool,
        existing: LastCullRecord,
        fileManager: FileManager,
        restored: (URL) -> RestoredCull
    ) -> LastCullRecord? {
        if existing.hasOpenCull { return nil }
        let raceFolder = DestinationLayout.runFolder(in: destinationRoot, eventName: raceName)
        guard let latest = latestOpenable(
            in: raceFolder,
            destinationRoot: destinationRoot,
            fileManager: fileManager,
            restored: restored
        ) else {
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

    /// One disk pass for launch, cleanup, and card switches. Each card folder is read once.
    public static func loadOpenSnapshot(
        record: LastCullRecord,
        raceName: String,
        openRoot: URL,
        boundRoot: URL?,
        formRoot: URL?,
        usesDefaultDestination: Bool,
        fileManager: FileManager = .default
    ) -> OpenCullSnapshot {
        var cache: [String: RestoredCull] = [:]
        func restored(at folder: URL) -> RestoredCull {
            let key = folder.standardizedFileURL.path
            if let cached = cache[key] { return cached }
            let loaded = CullRestore.load(runFolder: folder, fileManager: fileManager)
            cache[key] = loaded
            return loaded
        }

        var reconciled = reconcile(
            record: record,
            destinationRoot: openRoot,
            boundRoot: boundRoot,
            fileManager: fileManager,
            restored: restored(at:)
        )
        if reconciled.folder == nil || !reconciled.record.hasOpenCull,
           let formRoot,
           let adopted = recordOpeningLatest(
               raceName: raceName,
               destinationRoot: formRoot,
               usesDefaultDestination: usesDefaultDestination,
               existing: reconciled.record,
               fileManager: fileManager,
               restored: restored(at:)
           ) {
            reconciled = reconcile(
                record: adopted,
                destinationRoot: formRoot,
                boundRoot: boundRoot ?? formRoot,
                fileManager: fileManager,
                restored: restored(at:)
            )
        }

        let record = reconciled.record
        let shouldClearStore = !(record.hasOpenCull || !record.boundSourcePath.isEmpty)
        guard let folder = reconciled.folder, record.hasOpenCull else {
            return OpenCullSnapshot(
                record: record,
                folder: nil,
                restored: .empty,
                cards: [],
                catalogs: [:],
                fieldCounts: FieldCopyCounts(),
                shouldClearStore: shouldClearStore
            )
        }

        let restoredCull = restored(at: folder)
        let raceFolder: URL
        if record.openCardNumber != nil && !record.openIsLegacy {
            raceFolder = folder.deletingLastPathComponent()
        } else {
            raceFolder = folder
        }
        let cards = openableCards(
            in: raceFolder,
            destinationRoot: openRoot,
            fileManager: fileManager,
            restored: restored(at:)
        )
        var catalogs: [String: RestoredCull] = [:]
        for card in cards {
            if let cardFolder = CullPaths.resolve(root: openRoot, relativeFolder: card.relativeFolder) {
                catalogs[card.relativeFolder] = restored(at: cardFolder)
            }
        }
        if catalogs[record.openRelativeFolder] == nil {
            catalogs[record.openRelativeFolder] = restoredCull
        }
        let fieldCounts = ProductionCleaner.counts(runFolder: folder, fileManager: fileManager)
        return OpenCullSnapshot(
            record: record,
            folder: folder,
            restored: restoredCull,
            cards: cards,
            catalogs: catalogs,
            fieldCounts: fieldCounts,
            shouldClearStore: shouldClearStore
        )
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
