import Foundation

/// What to do before reading a JPEG off the card.
public enum SkipProbe: Equatable, Sendable {
    /// No logged photo has this filename and size. Score it. The full read still happens for scoring.
    case process
    /// A logged photo has this filename and size. Read the small EXIF header and confirm the full key before skipping.
    case confirmDate
    /// The full key is already in the log for this kind of run.
    case skip
}

/// Resume skip checks. Filename plus size is cheap. The EXIF date is the safety check when a skip is possible.
public enum LoggedPhotoSkip {
    /// Cheap look at filename and size only. Does not open the JPEG.
    public static func probe(
        store: ManifestStore,
        filename: String,
        fileSize: Int64,
        dryRun: Bool
    ) -> SkipProbe {
        if store.hasSkippableNameSize(filename: filename, fileSize: fileSize, dryRun: dryRun) {
            return .confirmDate
        }
        return .process
    }

    /// Full key check after the EXIF date is known. Same rule as `ManifestStore.shouldSkip`.
    public static func probe(
        store: ManifestStore,
        filename: String,
        dateTimeOriginal: String,
        fileSize: Int64,
        dryRun: Bool
    ) -> SkipProbe {
        let key = PhotoKey(filename: filename, dateTimeOriginal: dateTimeOriginal, fileSize: fileSize)
        if store.shouldSkip(key: key.value, dryRun: dryRun) {
            return .skip
        }
        return .process
    }

    /// True when a skip is possible from filename and size, so the caller should read the EXIF header next.
    public static func needsHeader(
        store: ManifestStore,
        filename: String,
        fileSize: Int64,
        dryRun: Bool
    ) -> Bool {
        probe(store: store, filename: filename, fileSize: fileSize, dryRun: dryRun) == .confirmDate
    }
}

extension ManifestStore {
    /// Logged rows with this filename and byte size. Used to decide whether an EXIF header read is needed.
    public func entries(filename: String, fileSize: Int64) -> [ManifestEntry] {
        latest.values.filter { entry in
            entry.filename == filename && entry.fileSize == fileSize
        }
    }

    /// A skip is possible only when a matching row would actually be skipped for this kind of run.
    /// Dry-run rows do not count on a real copy run.
    public func hasSkippableNameSize(filename: String, fileSize: Int64, dryRun: Bool) -> Bool {
        entries(filename: filename, fileSize: fileSize).contains { entry in
            if dryRun { return true }
            return !entry.dryRun
        }
    }

    /// Filename and size match more than one logged photo, so the EXIF date has to pick the right one.
    public func nameSizeIsAmbiguous(filename: String, fileSize: Int64) -> Bool {
        entries(filename: filename, fileSize: fileSize).count > 1
    }
}
