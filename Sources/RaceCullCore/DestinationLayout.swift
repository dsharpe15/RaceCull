import Foundation

public enum DestinationLayout {
    public static let configFileName = "racecull-config.json"
    public static let modelFileName = "racecull-model.json"
    public static let manifestFileName = "cull-manifest.jsonl"
    public static let csvFileName = "cull-features.csv"
    public static let summaryFileName = "cull-summary.txt"
    public static let usedConfigFileName = "racecull-config.used.json"

    public static let t1RescueFolder = "T1Rescue"

    /// Folders auto-cull writes into. `T1Rescue` is review-only and is not in this list.
    public static func autoCullFolders() -> [String] {
        ["T1", "T2", "T3"] + RejectReason.allCases.map { "Rejects/\($0.folderName)" }
    }

    /// Top-level review folders, including the Wave 2 rescue bucket.
    public static let reviewFolders = ["T1", "T1Rescue", "T2", "T3", "Rejects"]

    public static func folder(tier: Tier, reason: RejectReason?) -> String {
        switch tier {
        case .t1: return "T1"
        case .t1Rescue: return t1RescueFolder
        case .t2: return "T2"
        case .t3: return "T3"
        case .reject:
            return "Rejects/\(reason?.folderName ?? RejectReason.blur.folderName)"
        }
    }

    public static func tierFolders() -> [String] {
        autoCullFolders()
    }

    /// Never overwrites. `DSC00001.JPG` becomes `DSC00001_2.JPG` when the name is taken.
    /// Comparison is case-insensitive because the iPad volume is case-insensitive.
    public static func uniqueFilename(preferred: String, used: Set<String>) -> String {
        let usedLower = Set(used.map { $0.lowercased() })
        if !usedLower.contains(preferred.lowercased()) { return preferred }
        let ext = (preferred as NSString).pathExtension
        let base = (preferred as NSString).deletingPathExtension
        var suffix = 2
        while suffix < 100000 {
            let candidate = ext.isEmpty ? "\(base)_\(suffix)" : "\(base)_\(suffix).\(ext)"
            if !usedLower.contains(candidate.lowercased()) { return candidate }
            suffix += 1
        }
        return ext.isEmpty ? "\(base)_\(suffix)" : "\(base)_\(suffix).\(ext)"
    }

    /// Blank event name means flat `T1` / `T2` / `T3` / `Rejects` directly inside `destination`.
    /// A typed name adds one race subfolder so back-to-back races stay apart.
    /// Each card of that race then gets its own `Card 1`, `Card 2`, … folder. See `CardFolders`.
    /// Whitespace-only input is blank. `sanitizeRaceName` still turns a blank string into a date;
    /// call this when the field itself decides the layout.
    public static func eventFolderName(_ raw: String, date: Date = Date(), timeZone: TimeZone = .current) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let sanitized = sanitizeRaceName(trimmed, date: date, timeZone: timeZone)
        if sanitized.isEmpty { return nil }
        return sanitized
    }

    public static func runFolder(in destination: URL, eventName: String, date: Date = Date(), timeZone: TimeZone = .current) -> URL {
        guard let folder = eventFolderName(eventName, date: date, timeZone: timeZone) else {
            return destination
        }
        return destination.appendingPathComponent(folder, isDirectory: true)
    }

    public static func sanitizeRaceName(_ raw: String, date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = trimmed.isEmpty ? dayString(date, timeZone: timeZone) : trimmed
        var output = ""
        var lastDash = false
        for scalar in source.unicodeScalars {
            let character = Character(scalar)
            let ascii = scalar.value < 128
            let alphanumeric = CharacterSet.alphanumerics.contains(scalar)
            if ascii && (alphanumeric || character == "-" || character == "_") {
                output.append(character)
                lastDash = false
            } else if character == " " || character == "/" || character == ":" {
                if !lastDash && !output.isEmpty {
                    output.append("-")
                    lastDash = true
                }
            }
        }
        while output.hasSuffix("-") { output.removeLast() }
        if output.isEmpty { output = dayString(date, timeZone: timeZone) }
        if output.count > 60 { output = String(output.prefix(60)) }
        return output
    }

    public static func dayString(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    public static func isJPEG(filename: String) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return ext == "jpg" || ext == "jpeg"
    }
}

public struct CullDecision: Equatable, Sendable {
    public var tier: Tier
    public var folder: String
    public var primaryReason: RejectReason?
    public var secondaryReasons: [RejectReason]
    public var closenessToT3: Double
    public var exposureDirection: ExposureDirection
    public var grade: Double
    public var notes: String

    public init(
        tier: Tier,
        folder: String,
        primaryReason: RejectReason?,
        secondaryReasons: [RejectReason],
        closenessToT3: Double,
        exposureDirection: ExposureDirection,
        grade: Double,
        notes: String
    ) {
        self.tier = tier
        self.folder = folder
        self.primaryReason = primaryReason
        self.secondaryReasons = secondaryReasons
        self.closenessToT3 = closenessToT3
        self.exposureDirection = exposureDirection
        self.grade = grade
        self.notes = notes
    }
}

public enum CullPipeline {
    public static func decide(features: PhotoFeatures, config: CullConfig, model: GradeModel) -> CullDecision {
        let outcome = TierClassifier.classify(features, config: config)
        let grade = model.grade(for: features, config: config)
        return CullDecision(
            tier: outcome.tier,
            folder: DestinationLayout.folder(tier: outcome.tier, reason: outcome.primaryReason),
            primaryReason: outcome.primaryReason,
            secondaryReasons: outcome.secondaryReasons,
            closenessToT3: outcome.closenessToT3,
            exposureDirection: outcome.exposureDirection,
            grade: grade,
            notes: outcome.notes
        )
    }
}
