import XCTest
@testable import RaceCullCore

final class ResumeAndSkipTests: XCTestCase {
    func testRealResumeSeedsFolderCountsIncludingT1RescueAndLeavesDeletedRejectsOut() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        _ = try fixture.write("t1", to: "T1/DSC00001.JPG")
        _ = try fixture.write("rescue", to: "T1Rescue/DSC00002.JPG")
        _ = try fixture.write("t2", to: "T2/DSC00003.JPG")
        _ = try fixture.write("t3", to: "T3/DSC00004.JPG")
        _ = try fixture.write("reject", to: "Rejects/Blur/DSC00005.JPG")
        try fixture.writeManifest([
            entry(name: "DSC00001.JPG", date: "2024:11:24 09:15:32", size: 20, tier: "T1", path: "T1/DSC00001.JPG", dryRun: false),
            entry(name: "DSC00002.JPG", date: "2024:11:24 09:15:33", size: 21, tier: "T1Rescue", path: "T1Rescue/DSC00002.JPG", dryRun: false),
            entry(name: "DSC00003.JPG", date: "2024:11:24 09:15:34", size: 22, tier: "T2", path: "T2/DSC00003.JPG", dryRun: false),
            entry(name: "DSC00004.JPG", date: "2024:11:24 09:15:35", size: 23, tier: "T3", path: "T3/DSC00004.JPG", dryRun: false),
            entry(name: "DSC00005.JPG", date: "2024:11:24 09:15:36", size: 24, tier: "Reject", path: "Rejects/Blur/DSC00005.JPG", dryRun: false),
            entry(name: "DSC00006.JPG", date: "2024:11:24 09:15:37", size: 25, tier: "Reject", path: "", dryRun: false),
            entry(name: "DSC00007.JPG", date: "2024:11:24 09:15:38", size: 26, tier: "T2", path: "T2/DSC00007.JPG", dryRun: true)
        ])

        let seeded = ResumeCounts.seed(runFolder: fixture.runFolder, dryRun: false)
        XCTAssertEqual(seeded, TierCounts(t1: 1, t1Rescue: 1, t2: 1, t3: 1, rejects: 1))

        let afterKeeper = ResumeCounts.adding("T1", to: seeded)
        XCTAssertEqual(afterKeeper, TierCounts(t1: 2, t1Rescue: 1, t2: 1, t3: 1, rejects: 1))
        let afterReject = ResumeCounts.adding("Reject", to: afterKeeper)
        XCTAssertEqual(afterReject.rejects, 2)
        XCTAssertEqual(afterReject.t1Rescue, 1)
        XCTAssertEqual(ResumeCounts.adding("T1Rescue", to: afterReject).t1Rescue, 1)
    }

    func testDryRunResumeSeedsLoggedDryRunCountsAndIgnoresCopiedFolders() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        _ = try fixture.write("copied", to: "T1/DSC00001.JPG")
        try fixture.writeManifest([
            entry(name: "DSC00001.JPG", date: "2024:11:24 09:15:32", size: 20, tier: "T1", path: "T1/DSC00001.JPG", dryRun: false),
            entry(name: "DSC00010.JPG", date: "2024:11:24 10:00:00", size: 30, tier: "T1", path: "", dryRun: true),
            entry(name: "DSC00011.JPG", date: "2024:11:24 10:00:01", size: 31, tier: "T2", path: "", dryRun: true),
            entry(name: "DSC00012.JPG", date: "2024:11:24 10:00:02", size: 32, tier: "T3", path: "", dryRun: true),
            entry(name: "DSC00013.JPG", date: "2024:11:24 10:00:03", size: 33, tier: "Reject", path: "", dryRun: true),
            entry(name: "DSC00014.JPG", date: "2024:11:24 10:00:04", size: 34, tier: "Reject", path: "", dryRun: true)
        ])

        let dry = ResumeCounts.seed(runFolder: fixture.runFolder, dryRun: true)
        XCTAssertEqual(dry, TierCounts(t1: 1, t1Rescue: 0, t2: 1, t3: 1, rejects: 2))

        let real = ResumeCounts.seed(runFolder: fixture.runFolder, dryRun: false)
        XCTAssertEqual(real, TierCounts(t1: 1, t1Rescue: 0, t2: 0, t3: 0, rejects: 0))
    }

    func testFreshFolderSeedsZeroCounts() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        XCTAssertEqual(ResumeCounts.seed(runFolder: fixture.runFolder, dryRun: false), TierCounts())
        XCTAssertEqual(ResumeCounts.seed(runFolder: fixture.runFolder, dryRun: true), TierCounts())
    }

    func testCheapSkipNeedsNoHeaderWhenFilenameAndSizeAreNew() {
        let store = ManifestStore(entriesInOrder: [
            entry(name: "DSC00001.JPG", date: "2024:11:24 09:15:32", size: 20, tier: "T1", path: "T1/DSC00001.JPG", dryRun: false)
        ])
        XCTAssertEqual(
            LoggedPhotoSkip.probe(store: store, filename: "DSC00002.JPG", fileSize: 20, dryRun: false),
            .process
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(store: store, filename: "DSC00001.JPG", fileSize: 21, dryRun: false),
            .process
        )
        XCTAssertFalse(LoggedPhotoSkip.needsHeader(store: store, filename: "DSC00099.JPG", fileSize: 99, dryRun: false))
    }

    func testSkipConfirmsExifDateBeforeTreatingAPhotoAsAlreadyLogged() {
        let logged = entry(name: "DSC00001.JPG", date: "2024:11:24 09:15:32", size: 20, tier: "T1", path: "T1/DSC00001.JPG", dryRun: false)
        let store = ManifestStore(entriesInOrder: [logged])

        XCTAssertEqual(
            LoggedPhotoSkip.probe(store: store, filename: "DSC00001.JPG", fileSize: 20, dryRun: false),
            .confirmDate
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(
                store: store,
                filename: "DSC00001.JPG",
                dateTimeOriginal: "2024:11:24 09:15:32",
                fileSize: 20,
                dryRun: false
            ),
            .skip
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(
                store: store,
                filename: "DSC00001.JPG",
                dateTimeOriginal: "2025:04:02 08:01:00",
                fileSize: 20,
                dryRun: false
            ),
            .process
        )
    }

    func testSameFilenameAndSizeWithDifferentDatesAreNotFalseSkipped() {
        let first = entry(name: "DSC00001.JPG", date: "2024:11:24 09:15:32", size: 20, tier: "T1", path: "T1/DSC00001.JPG", dryRun: false)
        let second = entry(name: "DSC00001.JPG", date: "2025:04:02 08:01:00", size: 20, tier: "T2", path: "T2/DSC00001_2.JPG", dryRun: false)
        let store = ManifestStore(entriesInOrder: [first, second])

        XCTAssertTrue(store.nameSizeIsAmbiguous(filename: "DSC00001.JPG", fileSize: 20))
        XCTAssertEqual(
            LoggedPhotoSkip.probe(store: store, filename: "DSC00001.JPG", fileSize: 20, dryRun: false),
            .confirmDate
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(
                store: store,
                filename: "DSC00001.JPG",
                dateTimeOriginal: "2024:11:24 09:15:32",
                fileSize: 20,
                dryRun: false
            ),
            .skip
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(
                store: store,
                filename: "DSC00001.JPG",
                dateTimeOriginal: "2025:04:02 08:01:00",
                fileSize: 20,
                dryRun: false
            ),
            .skip
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(
                store: store,
                filename: "DSC00001.JPG",
                dateTimeOriginal: "2026:01:01 12:00:00",
                fileSize: 20,
                dryRun: false
            ),
            .process
        )
    }

    func testDryRunRowsDoNotSkipARealCopyRun() {
        let dry = entry(name: "DSC00001.JPG", date: "2024:11:24 09:15:32", size: 20, tier: "T1", path: "", dryRun: true)
        let store = ManifestStore(entriesInOrder: [dry])

        XCTAssertEqual(
            LoggedPhotoSkip.probe(store: store, filename: "DSC00001.JPG", fileSize: 20, dryRun: true),
            .confirmDate
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(
                store: store,
                filename: "DSC00001.JPG",
                dateTimeOriginal: "2024:11:24 09:15:32",
                fileSize: 20,
                dryRun: true
            ),
            .skip
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(store: store, filename: "DSC00001.JPG", fileSize: 20, dryRun: false),
            .process
        )
        XCTAssertEqual(
            LoggedPhotoSkip.probe(
                store: store,
                filename: "DSC00001.JPG",
                dateTimeOriginal: "2024:11:24 09:15:32",
                fileSize: 20,
                dryRun: false
            ),
            .process
        )
    }

    func testDeletedRejectStillSkipsOnResumeWithoutACopiedFile() {
        let deleted = entry(name: "DSC00008.JPG", date: "2024:11:24 09:15:40", size: 40, tier: "Reject", path: "", dryRun: false)
        let store = ManifestStore(entriesInOrder: [deleted])
        XCTAssertEqual(
            LoggedPhotoSkip.probe(store: store, filename: "DSC00008.JPG", fileSize: 40, dryRun: false),
            .confirmDate
        )
        XCTAssertTrue(store.shouldSkip(key: deleted.key, dryRun: false))
        XCTAssertEqual(
            LoggedPhotoSkip.probe(
                store: store,
                filename: "DSC00008.JPG",
                dateTimeOriginal: "2024:11:24 09:15:40",
                fileSize: 40,
                dryRun: false
            ),
            .skip
        )
    }

    func testBackgroundPauseAutoResumesAndManualPauseDoesNot() {
        XCTAssertEqual(RunPausePolicy.causeAfterBackgroundExpiration(current: nil), .background)
        XCTAssertEqual(RunPausePolicy.causeAfterBackgroundExpiration(current: .background), .background)
        XCTAssertEqual(RunPausePolicy.causeAfterBackgroundExpiration(current: .user), .user)

        XCTAssertTrue(RunPausePolicy.shouldPauseWhenBackgroundTimeExpires(isRunning: true))
        XCTAssertFalse(RunPausePolicy.shouldPauseWhenBackgroundTimeExpires(isRunning: false))

        XCTAssertTrue(RunPausePolicy.shouldAutoResume(cause: .background, isPaused: true, isForeground: true))
        XCTAssertFalse(RunPausePolicy.shouldAutoResume(cause: .background, isPaused: true, isForeground: false))
        XCTAssertFalse(RunPausePolicy.shouldAutoResume(cause: .background, isPaused: false, isForeground: true))
        XCTAssertFalse(RunPausePolicy.shouldAutoResume(cause: .user, isPaused: true, isForeground: true))
        XCTAssertFalse(RunPausePolicy.shouldAutoResume(cause: nil, isPaused: true, isForeground: true))
    }

    private func entry(
        name: String,
        date: String,
        size: Int64,
        tier: String,
        path: String,
        dryRun: Bool
    ) -> ManifestEntry {
        let key = PhotoKey(filename: name, dateTimeOriginal: date, fileSize: size)
        return ManifestEntry(
            filename: name,
            dateTimeOriginal: date,
            fileSize: size,
            key: key.value,
            sourceRelativePath: "DCIM/\(name)",
            tier: tier,
            destinationRelativePath: path,
            grade: 55,
            primaryReason: tier == "Reject" ? "blur" : "",
            secondaryReasons: [],
            closenessToT3: 12,
            exposureDirection: "none",
            dryRun: dryRun,
            processedAt: "2024-11-24T14:15:32Z"
        )
    }

    private struct Fixture {
        let runFolder: URL

        init() throws {
            runFolder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("racecull-resume-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: runFolder, withIntermediateDirectories: true)
        }

        func write(_ body: String, to relative: String) throws -> URL {
            let parts = relative.split(separator: "/").map(String.init)
            var url = runFolder
            for part in parts.dropLast() {
                url.appendPathComponent(part, isDirectory: true)
            }
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            url.appendPathComponent(parts.last ?? "file")
            try Data(body.utf8).write(to: url)
            return url
        }

        func writeManifest(_ entries: [ManifestEntry]) throws {
            let appender = try LineAppender(creatingAt: RunFolderPaths.manifestURL(runFolder: runFolder))
            for entry in entries { try appender.append(entry) }
            try appender.close()
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: runFolder)
        }
    }
}
