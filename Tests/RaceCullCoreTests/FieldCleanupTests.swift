import XCTest
@testable import RaceCullCore

final class FieldCleanupTests: XCTestCase {
    func testByteFormatAndConfirmationCopy() {
        XCTAssertEqual(ProductionCleaner.formatBytes(0), "0.0 MB")
        XCTAssertEqual(ProductionCleaner.formatBytes(1_048_576), "1.0 MB")
        XCTAssertEqual(ProductionCleaner.formatBytes(1_610_612_736), "1.50 GB")
        let clear = ProductionCleaner.confirmation(scope: .rejects, fileCount: 12, byteCount: 1_048_576)
        XCTAssertEqual(clear, "Clear 12 files (1.0 MB freed). Your SD card is untouched.")
        let wipe = ProductionCleaner.confirmation(scope: .productionCopies, fileCount: 1, byteCount: 1_610_612_736)
        XCTAssertEqual(wipe, "Delete 1 file (1.50 GB freed). Your SD card is untouched.")
        XCTAssertTrue(clear.contains("Your SD card is untouched."))
        XCTAssertTrue(wipe.contains("Your SD card is untouched."))
    }

    func testClearRejectsKeepsKeepersLogsAndTheCard() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let recorder = RecordingFileManager()
        let card = try fixture.write("card-original", to: "card/DCIM/DSC00007.JPG", insideRun: false)
        let blur = try fixture.write("blur-copy", to: "Rejects/Blur/DSC00007.JPG")
        let exposure = try fixture.write("exposure-copy", to: "Rejects/Exposure/DSC00008.JPG")
        let near = try fixture.write("near-copy", to: "Rejects/NearMiss/DSC00009.JPG")
        let keeper = try fixture.write("keeper", to: "T1/DSC00001.JPG")
        let second = try fixture.write("second", to: "T2/DSC00002.JPG")
        let note = try fixture.write("not-a-jpeg", to: "T3/readme.txt")
        let logJPEG = try fixture.write("log-jpeg", to: "logs/keep.jpg")
        let loose = try fixture.write("loose", to: "loose.JPG")
        let csv = "filename,key\nDSC00001.JPG,k\n"
        let csvURL = fixture.runFolder.appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent(DestinationLayout.csvFileName)
        try Data(csv.utf8).write(to: csvURL)
        let blurEntry = entry(name: "DSC00007.JPG", tier: "Reject", reason: "blur", path: "Rejects/Blur/DSC00007.JPG")
        let exposureEntry = entry(name: "DSC00008.JPG", tier: "Reject", reason: "exposure", path: "Rejects/Exposure/DSC00008.JPG")
        let keeperEntry = entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG")
        try fixture.writeManifest([blurEntry, exposureEntry, keeperEntry])

        let plan = ProductionCleaner.plan(scope: .rejects, runFolder: fixture.runFolder)
        XCTAssertEqual(plan.fileCount, 3)
        XCTAssertEqual(plan.byteCount, Int64(blurBytes(blur) + blurBytes(exposure) + blurBytes(near)))
        XCTAssertTrue(plan.message.contains("Clear 3 files"))
        XCTAssertTrue(plan.message.contains("Your SD card is untouched."))
        let counts = ProductionCleaner.counts(runFolder: fixture.runFolder)
        XCTAssertEqual(counts.rejects, 3)
        XCTAssertEqual(counts.production, 5)

        let result = try ProductionCleaner.perform(plan, runFolder: fixture.runFolder, now: fixture.now, fileManager: recorder)
        XCTAssertEqual(result.deletedCount, 3)
        XCTAssertEqual(result.failedCount, 0)
        XCTAssertFalse(result.manifestReset)
        XCTAssertFalse(FileManager.default.fileExists(atPath: blur.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: exposure.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: near.path))
        XCTAssertEqual(try Data(contentsOf: keeper), Data("keeper".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("second".utf8))
        XCTAssertEqual(try Data(contentsOf: note), Data("not-a-jpeg".utf8))
        XCTAssertEqual(try Data(contentsOf: logJPEG), Data("log-jpeg".utf8))
        XCTAssertEqual(try Data(contentsOf: loose), Data("loose".utf8))
        XCTAssertEqual(try Data(contentsOf: card), Data("card-original".utf8))
        XCTAssertEqual(try String(contentsOf: csvURL, encoding: .utf8), csv)

        let runRoot = fixture.runFolder.standardizedFileURL.resolvingSymlinksInPath().path
        XCTAssertEqual(recorder.removed.count, 3)
        for path in recorder.removed {
            XCTAssertTrue(path.hasPrefix(runRoot + "/"))
            XCTAssertFalse(path.hasPrefix(card.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path))
        }

        let store = try ManifestStore.load(from: fixture.manifestURL)
        let deletedBlur = try XCTUnwrap(store.latest[blurEntry.key])
        XCTAssertEqual(deletedBlur.destinationRelativePath, "")
        XCTAssertTrue(deletedBlur.secondaryReasons.contains(CopiedPhotoDeleter.copyDeletedMarker))
        XCTAssertTrue(store.shouldSkip(key: blurEntry.key, dryRun: false))
        XCTAssertEqual(store.latest[exposureEntry.key]?.destinationRelativePath, "")
        XCTAssertEqual(store.latest[keeperEntry.key]?.destinationRelativePath, "T1/DSC00001.JPG")
        XCTAssertTrue(store.shouldSkip(key: keeperEntry.key, dryRun: false))
        XCTAssertEqual(ReviewCatalog.counts(entries: store.entries), TierCounts(t1: 1, t2: 0, t3: 0, rejects: 0))
        XCTAssertEqual(ProductionCleaner.counts(runFolder: fixture.runFolder).rejects, 0)
        XCTAssertEqual(ProductionCleaner.counts(runFolder: fixture.runFolder).production, 2)
    }

    func testDeleteProductionCopiesResetsTheManifestAndLeavesTheCard() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let card = try fixture.write("do-not-touch", to: "card/DSC00001.JPG", insideRun: false)
        _ = try fixture.write("t1", to: "T1/DSC00001.JPG")
        _ = try fixture.write("rescue", to: "T1Rescue/DSC00005.JPG")
        _ = try fixture.write("t2", to: "T2/DSC00002.JPG")
        _ = try fixture.write("t3", to: "T3/DSC00003.JPEG")
        _ = try fixture.write("reject", to: "Rejects/Manual/DSC00004.JPG")
        let sidecar = try fixture.write("sidecar", to: "T1/DSC00001.ARW")
        let entryKept = entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG", source: "DCIM/DSC00001.JPG")
        try fixture.writeManifest([entryKept])
        let logBody = "summary stays archived"
        let summaryURL = fixture.runFolder.appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent(DestinationLayout.summaryFileName)
        try Data(logBody.utf8).write(to: summaryURL)
        let manifestBefore = try String(contentsOf: fixture.manifestURL, encoding: .utf8)
        XCTAssertTrue(manifestBefore.contains("DSC00001.JPG"))

        let plan = ProductionCleaner.plan(scope: .productionCopies, runFolder: fixture.runFolder)
        XCTAssertEqual(plan.fileCount, 5)
        XCTAssertTrue(plan.message.contains("Delete 5 files"))
        XCTAssertTrue(plan.message.contains("Your SD card is untouched."))

        let result = try ProductionCleaner.perform(plan, runFolder: fixture.runFolder, now: fixture.now)
        XCTAssertEqual(result.deletedCount, 5)
        XCTAssertEqual(result.failedCount, 0)
        XCTAssertTrue(result.manifestReset)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1/DSC00001.JPG").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1Rescue/DSC00005.JPG").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T2/DSC00002.JPG").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T3/DSC00003.JPEG").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("Rejects/Manual/DSC00004.JPG").path))
        XCTAssertEqual(try Data(contentsOf: sidecar), Data("sidecar".utf8))
        XCTAssertEqual(try Data(contentsOf: card), Data("do-not-touch".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.manifestURL.path))

        let store = try ManifestStore.load(from: fixture.manifestURL)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(store.shouldSkip(key: entryKept.key, dryRun: false))
        let stamp = ProductionCleaner.archiveStamp(fixture.now)
        let archive = fixture.runFolder
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("archive", isDirectory: true)
            .appendingPathComponent(stamp, isDirectory: true)
        let archived = archive.appendingPathComponent(DestinationLayout.manifestFileName)
        XCTAssertEqual(try String(contentsOf: archived, encoding: .utf8), manifestBefore)
        let archivedSummary = archive.appendingPathComponent(DestinationLayout.summaryFileName)
        XCTAssertEqual(try String(contentsOf: archivedSummary, encoding: .utf8), logBody)
        XCTAssertEqual(ProductionCleaner.counts(runFolder: fixture.runFolder).production, 0)
    }

    func testCleanupRefusesSymlinksOutOfTheRunFolderAndTheCard() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let recorder = RecordingFileManager()
        let card = try fixture.write("secret-card", to: "card/DSC00001.JPG", insideRun: false)
        let outsideDir = fixture.root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        let outsidePhoto = outsideDir.appendingPathComponent("DSC00050.JPG")
        try Data("outside".utf8).write(to: outsidePhoto)
        try FileManager.default.createSymbolicLink(
            at: fixture.runFolder.appendingPathComponent("Rejects"),
            withDestinationURL: card.deletingLastPathComponent()
        )
        let keeper = try fixture.write("keeper", to: "T1/DSC00002.JPG")
        try FileManager.default.createSymbolicLink(
            at: fixture.runFolder.appendingPathComponent("T1/linked.JPG"),
            withDestinationURL: card
        )

        let rejects = ProductionCleaner.plan(scope: .rejects, runFolder: fixture.runFolder)
        XCTAssertEqual(rejects.fileCount, 0)
        let production = ProductionCleaner.plan(scope: .productionCopies, runFolder: fixture.runFolder)
        XCTAssertEqual(production.files.map(\.relativePath), ["T1/DSC00002.JPG"])

        let linkedPlan = FieldCleanupPlan(
            scope: .productionCopies,
            files: [FieldCleanupFile(relativePath: "T1/linked.JPG", byteCount: 4)],
            message: "nope"
        )
        let refusedLink = try ProductionCleaner.perform(linkedPlan, runFolder: fixture.runFolder, fileManager: recorder)
        XCTAssertEqual(refusedLink.deletedCount, 0)
        XCTAssertEqual(refusedLink.failedCount, 1)
        XCTAssertFalse(refusedLink.manifestReset)
        XCTAssertEqual(try Data(contentsOf: card), Data("secret-card".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1/linked.JPG").path))

        let escape = FieldCleanupPlan(
            scope: .rejects,
            files: [FieldCleanupFile(relativePath: "../card/DSC00001.JPG", byteCount: 4)],
            message: "nope"
        )
        let refusedEscape = try ProductionCleaner.perform(escape, runFolder: fixture.runFolder, fileManager: recorder)
        XCTAssertEqual(refusedEscape.deletedCount, 0)
        XCTAssertEqual(refusedEscape.failedCount, 1)
        XCTAssertEqual(try Data(contentsOf: card), Data("secret-card".utf8))
        XCTAssertEqual(try Data(contentsOf: outsidePhoto), Data("outside".utf8))
        XCTAssertEqual(try Data(contentsOf: keeper), Data("keeper".utf8))
        XCTAssertTrue(recorder.removed.isEmpty)

        let wiped = try ProductionCleaner.perform(production, runFolder: fixture.runFolder, now: fixture.now, fileManager: recorder)
        XCTAssertEqual(wiped.deletedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: keeper.path))
        XCTAssertEqual(try Data(contentsOf: card), Data("secret-card".utf8))
        XCTAssertEqual(try Data(contentsOf: outsidePhoto), Data("outside".utf8))
        let runRoot = fixture.runFolder.standardizedFileURL.resolvingSymlinksInPath().path
        XCTAssertEqual(recorder.removed.count, 1)
        XCTAssertTrue(recorder.removed[0].hasPrefix(runRoot + "/T1/"))
    }

    func testASymlinkedManifestIsNotFollowedAndNothingIsDeleted() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let outside = fixture.root.appendingPathComponent("secret-manifest.jsonl")
        try Data("secret-log".utf8).write(to: outside)
        try FileManager.default.createDirectory(at: fixture.runFolder.appendingPathComponent("logs"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fixture.manifestURL, withDestinationURL: outside)
        let keeper = try fixture.write("still-here", to: "T1/DSC00003.JPG")
        let plan = ProductionCleaner.plan(scope: .productionCopies, runFolder: fixture.runFolder)
        XCTAssertEqual(plan.fileCount, 1)
        XCTAssertThrowsError(try ProductionCleaner.perform(plan, runFolder: fixture.runFolder)) { error in
            XCTAssertEqual(error as? FieldCleanupError, .outsideRunFolder)
        }
        XCTAssertEqual(try Data(contentsOf: keeper), Data("still-here".utf8))
        XCTAssertEqual(try Data(contentsOf: outside), Data("secret-log".utf8))
    }

    private func blurBytes(_ url: URL) -> Int {
        (try? Data(contentsOf: url).count) ?? -1
    }

    private func entry(
        name: String,
        tier: String,
        reason: String,
        path: String,
        source: String? = nil
    ) -> ManifestEntry {
        let key = PhotoKey(filename: name, dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 20)
        return ManifestEntry(
            filename: name,
            dateTimeOriginal: key.dateTimeOriginal,
            fileSize: key.fileSize,
            key: key.value,
            sourceRelativePath: source ?? "DCIM/\(name)",
            tier: tier,
            destinationRelativePath: path,
            grade: 22,
            primaryReason: reason,
            secondaryReasons: [],
            closenessToT3: 8,
            exposureDirection: "none",
            dryRun: false,
            processedAt: "2024-11-24T14:15:32Z"
        )
    }

    private final class RecordingFileManager: FileManager, @unchecked Sendable {
        var removed: [String] = []

        override func removeItem(at url: URL) throws {
            removed.append(url.standardizedFileURL.resolvingSymlinksInPath().path)
            try super.removeItem(at: url)
        }
    }

    private struct Fixture {
        let root: URL
        let runFolder: URL
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        var manifestURL: URL { RunFolderPaths.manifestURL(runFolder: runFolder) }

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("racecull-clean-\(UUID().uuidString)", isDirectory: true)
            runFolder = root.appendingPathComponent("CullMaster", isDirectory: true)
            try FileManager.default.createDirectory(at: runFolder, withIntermediateDirectories: true)
        }

        func write(_ body: String, to relative: String, insideRun: Bool = true) throws -> URL {
            let base = insideRun ? runFolder : root
            let parts = relative.split(separator: "/").map(String.init)
            var url = base
            for part in parts.dropLast() {
                url.appendPathComponent(part, isDirectory: true)
            }
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            url.appendPathComponent(parts.last ?? "file")
            try Data(body.utf8).write(to: url)
            return url
        }

        func writeManifest(_ entries: [ManifestEntry]) throws {
            let appender = try LineAppender(creatingAt: manifestURL)
            for entry in entries { try appender.append(entry) }
            try appender.close()
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
