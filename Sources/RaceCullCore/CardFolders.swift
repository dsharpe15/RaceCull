import Foundation

/// One card's folder inside a race, or the older layout that put T1–Rejects directly in the race folder.
public struct CardFolderInfo: Equatable, Sendable {
    public var number: Int?
    public var name: String
    public var isLegacy: Bool
    public var url: URL

    public init(number: Int?, name: String, isLegacy: Bool, url: URL) {
        self.number = number
        self.name = name
        self.isLegacy = isLegacy
        self.url = url
    }
}

public struct CardPrompt: Equatable, Sendable {
    public var title: String
    public var message: String
    public var confirmTitle: String
    public var cancelTitle: String
    public var nextNumber: Int

    public init(title: String, message: String, confirmTitle: String, cancelTitle: String, nextNumber: Int) {
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
        self.cancelTitle = cancelTitle
        self.nextNumber = nextNumber
    }
}

public enum CardPickDecision: Equatable, Sendable {
    /// Nothing has been culled for this race yet. Start creates Card 1 with no question.
    case automaticFirstCard
    /// This source already belongs to a card. Keep writing there.
    case resume(CardFolderInfo)
    /// Ask before creating the next card so two cards never share folders.
    case confirmNext(CardPrompt)
}

public enum RunPlacement: Equatable, Sendable {
    /// Blank race name. Copies stay directly in the destination, as before.
    case flat(URL)
    case ready(CardFolderInfo)
    case needsConfirmation(CardPrompt)
}

public enum CardFolders {
    public static func displayName(number: Int) -> String {
        "Card \(number)"
    }

    /// `Card 1` and `card 2` count. `Card1`, `Card 0`, and `Card 01` do not.
    public static func number(fromFolderName raw: String) -> Int? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "card"
        guard name.lowercased().hasPrefix(prefix) else { return nil }
        let rest = name.dropFirst(prefix.count)
        guard let first = rest.first, first == " " else { return nil }
        let digits = rest.drop(while: { $0 == " " })
        guard !digits.isEmpty, digits.allSatisfy({ $0.isNumber }) else { return nil }
        if digits.first == "0" { return nil }
        return Int(digits)
    }

    public static func sameRace(
        _ lhs: String,
        _ rhs: String,
        date: Date = Date(),
        timeZone: TimeZone = .current
    ) -> Bool {
        let left = DestinationLayout.eventFolderName(lhs, date: date, timeZone: timeZone)
        let right = DestinationLayout.eventFolderName(rhs, date: date, timeZone: timeZone)
        switch (left, right) {
        case (nil, nil):
            return true
        case let (l?, r?):
            return l.caseInsensitiveCompare(r) == .orderedSame
        default:
            return false
        }
    }

    /// A lone older folder is shown as Card 1. Once a real `Card 1` directory exists, the older folder keeps its own name.
    public static func legacyDisplayName(cardNumbers: Set<Int>) -> String {
        cardNumbers.contains(1) ? "Original folder" : "Card 1"
    }

    public static func list(in raceFolder: URL, fileManager: FileManager = .default) -> [CardFolderInfo] {
        let names = (try? fileManager.contentsOfDirectory(atPath: raceFolder.path)) ?? []
        var cards: [CardFolderInfo] = []
        var seenNumbers = Set<Int>()
        for name in names where !name.hasPrefix(".") {
            guard let number = number(fromFolderName: name) else { continue }
            let url = raceFolder.appendingPathComponent(name, isDirectory: true)
            guard isRealDirectory(url, fileManager: fileManager) else { continue }
            if seenNumbers.contains(number) {
                if let index = cards.firstIndex(where: { $0.number == number && !$0.isLegacy }),
                   cards[index].name != displayName(number: number),
                   name == displayName(number: number) {
                    cards[index] = CardFolderInfo(number: number, name: displayName(number: number), isLegacy: false, url: url)
                }
                continue
            }
            seenNumbers.insert(number)
            cards.append(CardFolderInfo(number: number, name: displayName(number: number), isLegacy: false, url: url))
        }
        if hasLegacyLayout(in: raceFolder, fileManager: fileManager) {
            cards.append(
                CardFolderInfo(
                    number: seenNumbers.contains(1) ? nil : 1,
                    name: legacyDisplayName(cardNumbers: seenNumbers),
                    isLegacy: true,
                    url: raceFolder
                )
            )
        }
        cards.sort { lhs, rhs in
            let left = lhs.number ?? 0
            let right = rhs.number ?? 0
            if left != right { return left < right }
            return lhs.isLegacy && !rhs.isLegacy
        }
        return cards
    }

    public static func nextNumber(in raceFolder: URL, fileManager: FileManager = .default) -> Int {
        var maxNumber = 0
        for card in list(in: raceFolder, fileManager: fileManager) {
            if card.isLegacy {
                maxNumber = max(maxNumber, 1)
            } else if let number = card.number {
                maxNumber = max(maxNumber, number)
            }
        }
        return maxNumber + 1
    }

    public static func prompt(raceName: String, nextNumber: Int) -> CardPrompt {
        let trimmed = raceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let race = trimmed.isEmpty ? "this race" : trimmed
        let card = displayName(number: nextNumber)
        return CardPrompt(
            title: "New card for \(race)?",
            message: "Create \(card) folders?",
            confirmTitle: "Create \(card)",
            cancelTitle: "Cancel",
            nextNumber: nextNumber
        )
    }

    public static func decidePick(
        raceName: String,
        raceFolder: URL,
        newSourcePath: String,
        boundSourcePath: String,
        boundRaceName: String,
        boundRelativeFolder: String,
        boundIsLegacy: Bool,
        destinationRoot: URL,
        fileManager: FileManager = .default
    ) -> CardPickDecision {
        if let resume = resumeFolder(
            raceName: raceName,
            raceFolder: raceFolder,
            newSourcePath: newSourcePath,
            boundSourcePath: boundSourcePath,
            boundRaceName: boundRaceName,
            boundRelativeFolder: boundRelativeFolder,
            boundIsLegacy: boundIsLegacy,
            destinationRoot: destinationRoot,
            fileManager: fileManager
        ) {
            return .resume(resume)
        }
        let existing = list(in: raceFolder, fileManager: fileManager)
        if existing.isEmpty {
            return .automaticFirstCard
        }
        return .confirmNext(prompt(raceName: raceName, nextNumber: nextNumber(in: raceFolder, fileManager: fileManager)))
    }

    public static func placementForRun(
        raceName: String,
        destinationRoot: URL,
        sourcePath: String,
        boundSourcePath: String,
        boundRaceName: String,
        boundRelativeFolder: String,
        boundIsLegacy: Bool,
        approvedNumber: Int?,
        fileManager: FileManager = .default,
        date: Date = Date(),
        timeZone: TimeZone = .current
    ) -> RunPlacement {
        guard DestinationLayout.eventFolderName(raceName, date: date, timeZone: timeZone) != nil else {
            return .flat(destinationRoot)
        }
        let raceFolder = DestinationLayout.runFolder(in: destinationRoot, eventName: raceName, date: date, timeZone: timeZone)
        if let approvedNumber, approvedNumber > 0 {
            return .ready(cardInfo(number: approvedNumber, in: raceFolder))
        }
        if let resume = resumeFolder(
            raceName: raceName,
            raceFolder: raceFolder,
            newSourcePath: sourcePath,
            boundSourcePath: boundSourcePath,
            boundRaceName: boundRaceName,
            boundRelativeFolder: boundRelativeFolder,
            boundIsLegacy: boundIsLegacy,
            destinationRoot: destinationRoot,
            fileManager: fileManager
        ) {
            return .ready(resume)
        }
        if list(in: raceFolder, fileManager: fileManager).isEmpty {
            return .ready(cardInfo(number: 1, in: raceFolder))
        }
        return .needsConfirmation(prompt(raceName: raceName, nextNumber: nextNumber(in: raceFolder, fileManager: fileManager)))
    }

    /// The card name to show on the “Copy into” line. Nil when the copies sit in the race folder itself.
    public static func plannedCardName(
        raceName: String,
        destinationRoot: URL,
        sourcePath: String,
        boundSourcePath: String,
        boundRaceName: String,
        boundRelativeFolder: String,
        boundIsLegacy: Bool,
        approvedNumber: Int?,
        fileManager: FileManager = .default
    ) -> String? {
        switch placementForRun(
            raceName: raceName,
            destinationRoot: destinationRoot,
            sourcePath: sourcePath,
            boundSourcePath: boundSourcePath,
            boundRaceName: boundRaceName,
            boundRelativeFolder: boundRelativeFolder,
            boundIsLegacy: boundIsLegacy,
            approvedNumber: approvedNumber,
            fileManager: fileManager
        ) {
        case .flat:
            return nil
        case .ready(let info):
            return info.isLegacy ? nil : info.name
        case .needsConfirmation:
            return nil
        }
    }

    /// Creates `Card N/T1`, `T1Rescue`, `T2`, `T3`, and `Rejects`. Does not copy or delete photos.
    @discardableResult
    public static func create(in raceFolder: URL, number: Int, fileManager: FileManager = .default) throws -> URL {
        let card = raceFolder.appendingPathComponent(displayName(number: number), isDirectory: true)
        for name in DestinationLayout.reviewFolders {
            try fileManager.createDirectory(
                at: card.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        return card
    }

    public static func hasLegacyLayout(in raceFolder: URL, fileManager: FileManager = .default) -> Bool {
        // Older culls have T1–Rejects and no T1Rescue folder. Those still open.
        let markers = ["T1", "T2", "T3", "Rejects"]
        let names = (try? fileManager.contentsOfDirectory(atPath: raceFolder.path)) ?? []
        for name in names where !name.hasPrefix(".") {
            guard markers.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            let url = raceFolder.appendingPathComponent(name, isDirectory: true)
            if isRealDirectory(url, fileManager: fileManager) { return true }
        }
        return false
    }

    private static func cardInfo(number: Int, in raceFolder: URL) -> CardFolderInfo {
        CardFolderInfo(
            number: number,
            name: displayName(number: number),
            isLegacy: false,
            url: raceFolder.appendingPathComponent(displayName(number: number), isDirectory: true)
        )
    }

    private static func resumeFolder(
        raceName: String,
        raceFolder: URL,
        newSourcePath: String,
        boundSourcePath: String,
        boundRaceName: String,
        boundRelativeFolder: String,
        boundIsLegacy: Bool,
        destinationRoot: URL,
        fileManager: FileManager
    ) -> CardFolderInfo? {
        guard CullPaths.samePath(newSourcePath, boundSourcePath) else { return nil }
        guard sameRace(raceName, boundRaceName) else { return nil }
        guard let boundURL = CullPaths.resolve(root: destinationRoot, relativeFolder: boundRelativeFolder) else { return nil }
        guard isRealDirectory(boundURL, fileManager: fileManager) else { return nil }
        guard CullPaths.isLocated(boundURL, inside: raceFolder) else { return nil }
        if !CullPaths.samePath(boundURL.path, raceFolder.path),
           let number = number(fromFolderName: boundURL.lastPathComponent) {
            return CardFolderInfo(number: number, name: displayName(number: number), isLegacy: false, url: boundURL)
        }
        if CullPaths.samePath(boundURL.path, raceFolder.path) {
            let legacy = boundIsLegacy || hasLegacyLayout(in: raceFolder, fileManager: fileManager)
            guard legacy else { return nil }
            let numbers = Set(list(in: raceFolder, fileManager: fileManager).compactMap { $0.isLegacy ? nil : $0.number })
            return CardFolderInfo(
                number: numbers.contains(1) ? nil : 1,
                name: legacyDisplayName(cardNumbers: numbers),
                isLegacy: true,
                url: raceFolder
            )
        }
        return nil
    }

    static func isRealDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil { return false }
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

public enum CullPaths {
    public static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    public static func samePath(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
        if left.isEmpty || right.isEmpty { return false }
        return canonicalPath(left).caseInsensitiveCompare(canonicalPath(right)) == .orderedSame
    }

    /// Empty string means `root` itself. `..` and absolute pieces are refused.
    public static func relativePath(from root: URL, to folder: URL) -> String? {
        let rootPath = canonicalPath(root.path)
        let folderPath = canonicalPath(folder.path)
        if folderPath.caseInsensitiveCompare(rootPath) == .orderedSame { return "" }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard folderPath.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        let relative = String(folderPath.dropFirst(prefix.count))
        guard RunFolderPaths.isSafeRelative(relative) else { return nil }
        return relative
    }

    public static func resolve(root: URL, relativeFolder: String) -> URL? {
        if relativeFolder.isEmpty { return root.standardizedFileURL }
        guard RunFolderPaths.isSafeRelative(relativeFolder) else { return nil }
        var url = root.standardizedFileURL
        for part in relativeFolder.split(separator: "/") {
            url.appendPathComponent(String(part), isDirectory: true)
        }
        return url
    }

    public static func isLocated(_ folder: URL, inside root: URL) -> Bool {
        let rootPath = canonicalPath(root.path)
        let folderPath = canonicalPath(folder.path)
        if folderPath.caseInsensitiveCompare(rootPath) == .orderedSame { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return folderPath.lowercased().hasPrefix(prefix.lowercased())
    }
}
