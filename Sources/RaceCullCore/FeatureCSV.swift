import Foundation

public struct FeatureLogRow: Equatable, Sendable {
    public var filename: String
    public var key: String
    public var dateTimeOriginal: String
    public var fileSize: Int64
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var features: PhotoFeatures
    public var decision: CullDecision
    public var dryRun: Bool
    public var processedAt: String

    public init(
        filename: String,
        key: String,
        dateTimeOriginal: String,
        fileSize: Int64,
        pixelWidth: Int,
        pixelHeight: Int,
        features: PhotoFeatures,
        decision: CullDecision,
        dryRun: Bool,
        processedAt: String
    ) {
        self.filename = filename
        self.key = key
        self.dateTimeOriginal = dateTimeOriginal
        self.fileSize = fileSize
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.features = features
        self.decision = decision
        self.dryRun = dryRun
        self.processedAt = processedAt
    }
}

public enum FeatureCSV {
    public static let header = [
        "filename",
        "manifest_key",
        "date_time_original",
        "file_size",
        "pixel_width",
        "pixel_height",
        "face_found",
        "face_sharpness",
        "frontal",
        "both_eyes",
        "face_size",
        "face_exposure",
        "edge_cut_or_blocked",
        "sharpest_tile",
        "background_sharpness",
        "subject_background_ratio",
        "mean_brightness",
        "highlight_clip",
        "shadow_clip",
        "misfire_empty",
        "grade",
        "tier",
        "destination",
        "primary_reason",
        "secondary_reasons",
        "closeness_to_t3",
        "exposure_direction",
        "yaw_degrees",
        "roll_degrees",
        "face_count",
        "dry_run",
        "processed_at",
        "notes"
    ].joined(separator: ",")

    public static func line(_ row: FeatureLogRow) -> String {
        let features = row.features
        let decision = row.decision
        let cells: [String] = [
            row.filename,
            row.key,
            row.dateTimeOriginal,
            String(row.fileSize),
            String(row.pixelWidth),
            String(row.pixelHeight),
            features.faceFound ? "1" : "0",
            format(features.faceSharpness),
            format(features.frontal),
            features.bothEyes ? "1" : "0",
            format(features.faceSize),
            format(features.faceExposure),
            features.edgeCutOrBlocked ? "1" : "0",
            format(features.sharpestTile),
            format(features.backgroundSharpness),
            format(features.subjectBackgroundRatio),
            format(features.meanBrightness),
            format(features.highlightClip),
            format(features.shadowClip),
            format(features.misfireEmpty),
            format(decision.grade, digits: 2),
            decision.tier.rawValue,
            decision.folder,
            decision.primaryReason?.rawValue ?? "",
            decision.secondaryReasons.map(\.rawValue).joined(separator: ";"),
            format(decision.closenessToT3, digits: 1),
            decision.exposureDirection.rawValue,
            features.yawDegrees.map { format($0, digits: 2) } ?? "",
            features.rollDegrees.map { format($0, digits: 2) } ?? "",
            String(features.faceCount),
            row.dryRun ? "1" : "0",
            row.processedAt,
            decision.notes
        ]
        return cells.map(escape).joined(separator: ",")
    }

    public static func escape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func format(_ value: Double, digits: Int = 6) -> String {
        guard value.isFinite else { return "" }
        return String(format: "%.\(digits)f", value)
    }
}
