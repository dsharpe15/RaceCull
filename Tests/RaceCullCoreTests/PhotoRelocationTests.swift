import XCTest
@testable import RaceCullCore

final class PhotoRelocationTests: XCTestCase {
    func testCopiedCatalogGroupsRejectSubfoldersAndSkipsDryRuns() {
        let reasons = ["blur", "exposure", "focus_miss", "empty", "near_miss"]
        let folders = ["Blur", "Exposure", "FocusMiss", "Empty", "NearMiss"]
        var entries: [ManifestEntry] = []
        for (reason, folder) in zip(reasons, folders) {
            entries.append(makeEntry(
                name: "\(folder).JPG",
                tier: "Reject",
                reason: reason,
                path: "Rejects/\(folder)/\(folder).JPG"
            ))
        }
        entries.append(makeEntry(name: "keep.JPG", tier: "T1", reason: "", path: "T1/keep.JPG", grade: 91))
        entries.append(makeEntry(name: "rescued.JPG", tier: "T1Rescue", reason: "", path: "T1Rescue/rescued.JPG", grade: 80))
        entries.append(makeEntry(name: "maybe.JPG", tier: "T2", reason: "", path: "T2/maybe.JPG"))
        entries.append(makeEntry(name: "sharp.JPG", tier: "T3", reason: "", path: "T3/sharp.JPG"))
        entries.append(makeEntry(name: "dry.JPG", tier: "T1", reason: "", path: "T1/dry.JPG", dryRun: true))
        entries.append(makeEntry(name: "unwritten.JPG", tier: "T2", reason: "", path: ""))

        let counts = ReviewCatalog.counts(entries: entries)
        XCTAssertEqual(counts, TierCounts(t1: 1, t1Rescue: 1, t2: 1, t3: 1, rejects: 5))

        let rejects = ReviewCatalog.photos(in: .rejects, entries: entries)
        XCTAssertEqual(rejects.count, 5)
        XCTAssertEqual(Set(rejects.map(\.copiedFilename)), Set(folders.map { "\($0).JPG" }))
        XCTAssertEqual(rejects.map(\.copiedFilename), rejects.map(\.copiedFilename).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertEqual(ReviewPhoto(entry: entries[0]).placeText, "Reject · Blur")
        XCTAssertEqual(ReviewPhoto(entry: entries[5]).placeText, "T1")
        XCTAssertEqual(ReviewPhoto(entry: entries[5]).gradePoints, 91)
        XCTAssertEqual(ReviewPhoto(entry: entries[6]).placeText, "T1Rescue")
        XCTAssertEqual(ReviewCatalog.bucket(of: entries[6]), .t1Rescue)
        XCTAssertTrue(ReviewCatalog.photos(in: .t1, entries: entries).allSatisfy { !$0.entry.dryRun })
    }

    func testGradeClampsToTheDisplayedRange() {
        let low = ReviewPhoto(entry: makeEntry(name: "a.JPG", tier: "T1", reason: "", path: "T1/a.JPG", grade: -4))
        let high = ReviewPhoto(entry: makeEntry(name: "b.JPG", tier: "T1", reason: "", path: "T1/b.JPG", grade: 140.2))
        let mid = ReviewPhoto(entry: makeEntry(name: "c.JPG", tier: "T1", reason: "", path: "T1/c.JPG", grade: 83.6))
        XCTAssertEqual(low.gradePoints, 0)
        XCTAssertEqual(high.gradePoints, 100)
        XCTAssertEqual(mid.gradePoints, 84)
    }

    func testShareddocumentsURLReplacesFileScheme() {
        let folder = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/ABC/Documents/RaceCull/Philadelphia", isDirectory: true)
        let shared = FilesLink.shareddocumentsURL(for: folder)
        let expected = folder.absoluteString.replacingOccurrences(of: "file://", with: "shareddocuments://")
        XCTAssertEqual(shared?.absoluteString, expected)
        XCTAssertEqual(shared?.scheme, "shareddocuments")
        XCTAssertTrue(shared?.absoluteString.contains("RaceCull/Philadelphia") == true)

        var web = URLComponents()
        web.scheme = "https"
        web.host = "example.com"
        XCTAssertNil(FilesLink.shareddocumentsURL(for: web.url!))
    }

    func testUnsafePathsNeverLeaveTheRunFolder() {
        XCTAssertFalse(RunFolderPaths.isSafeRelative("../card/DSC00001.JPG"))
        XCTAssertFalse(RunFolderPaths.isSafeRelative("/Volumes/SD/DCIM/DSC00001.JPG"))
        XCTAssertFalse(RunFolderPaths.isSafeRelative("T1/../../secret.JPG"))
        XCTAssertFalse(RunFolderPaths.isSafeRelative("T1//DSC00001.JPG"))
        XCTAssertFalse(RunFolderPaths.isSafeRelative(""))
        XCTAssertTrue(RunFolderPaths.isSafeRelative("Rejects/Blur/DSC00001.JPG"))
        XCTAssertTrue(RunFolderPaths.isSafeRelative("T1/DSC00001.JPG"))
    }

    func testMoveRelocatesOnlyTheCopyAndUpdatesTheManifest() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let card = try fixture.write("original-card", to: "card/DCIM/DSC00001.JPG", insideRun: false)
        let copied = try fixture.write("copied-body", to: "T2/DSC00001.JPG")
        let other = try fixture.write("leave-me", to: "T3/DSC00002.JPG")
        let entry = makeEntry(
            name: "DSC00001.JPG",
            tier: "T2",
            reason: "",
            path: "T2/DSC00001.JPG",
            grade: 77.2,
            source: "DCIM/DSC00001.JPG"
        )
        try fixture.writeManifest([entry])

        let moved = try CopiedPhotoMover.relocate(entry: entry, to: .t1, runFolder: fixture.runFolder, now: fixture.now)
        XCTAssertEqual(moved.tier, "T1")
        XCTAssertEqual(moved.destinationRelativePath, "T1/DSC00001.JPG")
        XCTAssertEqual(moved.grade, 77.2)
        XCTAssertEqual(moved.primaryReason, "")
        XCTAssertEqual(moved.key, entry.key)
        XCTAssertEqual(moved.sourceRelativePath, "DCIM/DSC00001.JPG")
        XCTAssertFalse(moved.dryRun)
        XCTAssertEqual(try Data(contentsOf: fixture.runFolder.appendingPathComponent("T1/DSC00001.JPG")), Data("copied-body".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copied.path))
        XCTAssertEqual(try Data(contentsOf: card), Data("original-card".utf8))
        XCTAssertEqual(try Data(contentsOf: other), Data("leave-me".utf8))

        let store = try ManifestStore.load(from: fixture.manifestURL)
        XCTAssertEqual(store.latest[entry.key]?.tier, "T1")
        XCTAssertEqual(store.latest[entry.key]?.destinationRelativePath, "T1/DSC00001.JPG")
        let lines = try String(contentsOf: fixture.manifestURL, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines.count, 2)
        let counts = ReviewCatalog.counts(entries: store.entries)
        XCTAssertEqual(counts, TierCounts(t1: 1, t2: 0, t3: 0, rejects: 0))
    }

    func testCollisionUsesUniqueFilenameAndDoesNotTouchTheCard() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let card = try fixture.write("card-bytes", to: "card/DSC00001.JPG", insideRun: false)
        _ = try fixture.write("already-there", to: "T1/DSC00001.JPG")
        _ = try fixture.write("taken-lower", to: "T1/dsc00001_2.jpg")
        _ = try fixture.write("moving", to: "T3/DSC00001.JPG")
        let entry = makeEntry(name: "DSC00001.JPG", tier: "T3", reason: "", path: "T3/DSC00001.JPG", source: card.path)

        let moved = try CopiedPhotoMover.relocate(entry: entry, to: .t1, runFolder: fixture.runFolder)
        XCTAssertEqual(moved.destinationRelativePath, "T1/DSC00001_3.JPG")
        XCTAssertEqual(try String(contentsOf: fixture.runFolder.appendingPathComponent("T1/DSC00001.JPG"), encoding: .utf8), "already-there")
        XCTAssertEqual(try String(contentsOf: fixture.runFolder.appendingPathComponent("T1/dsc00001_2.jpg"), encoding: .utf8), "taken-lower")
        XCTAssertEqual(try String(contentsOf: fixture.runFolder.appendingPathComponent("T1/DSC00001_3.JPG"), encoding: .utf8), "moving")
        XCTAssertEqual(try Data(contentsOf: card), Data("card-bytes".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T3/DSC00001.JPG").path))
    }

    func testRejectMovesIntoManualAndKeepMovesOutOfEveryRejectFolder() throws {
        let folders = ["Blur", "Exposure", "FocusMiss", "Empty", "NearMiss"]
        for folder in folders {
            let fixture = try Fixture()
            defer { fixture.cleanup() }
            let name = "DSC_\(folder).JPG"
            _ = try fixture.write("body", to: "Rejects/\(folder)/\(name)")
            let entry = makeEntry(
                name: name,
                tier: "Reject",
                reason: RejectReason.allCases.first { $0.folderName == folder }?.rawValue ?? "blur",
                path: "Rejects/\(folder)/\(name)"
            )
            let kept = try CopiedPhotoMover.relocate(entry: entry, to: ReviewBucket.keepDestination, runFolder: fixture.runFolder)
            XCTAssertEqual(kept.destinationRelativePath, "T1Rescue/\(name)")
            XCTAssertEqual(kept.tier, "T1Rescue")
            XCTAssertEqual(kept.primaryReason, "")
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("Rejects/\(folder)/\(name)").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1/\(name)").path))
        }

        let fixture = try Fixture()
        defer { fixture.cleanup() }
        _ = try fixture.write("body", to: "T1/DSC00009.JPG")
        let entry = makeEntry(name: "DSC00009.JPG", tier: "T1", reason: "", path: "T1/DSC00009.JPG", grade: 64)
        let rejected = try CopiedPhotoMover.relocate(entry: entry, to: .rejects, runFolder: fixture.runFolder)
        XCTAssertEqual(rejected.tier, "Reject")
        XCTAssertEqual(rejected.primaryReason, "manual")
        XCTAssertEqual(rejected.destinationRelativePath, "Rejects/Manual/DSC00009.JPG")
        XCTAssertEqual(rejected.grade, 64)
        XCTAssertEqual(ReviewPhoto(entry: rejected).placeText, "Reject · Manual")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("Rejects/Manual/DSC00009.JPG").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1/DSC00009.JPG").path))
    }

    func testStayingInTheSameFolderDoesNotRewriteTheFileOrManifest() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let file = try fixture.write("same", to: "T1/DSC00004.JPG")
        let entry = makeEntry(name: "DSC00004.JPG", tier: "T1", reason: "", path: "T1/DSC00004.JPG")
        try fixture.writeManifest([entry])
        let before = try Data(contentsOf: fixture.manifestURL)
        let result = try CopiedPhotoMover.relocate(entry: entry, to: .t1, runFolder: fixture.runFolder)
        XCTAssertEqual(result, entry)
        XCTAssertEqual(try Data(contentsOf: file), Data("same".utf8))
        XCTAssertEqual(try Data(contentsOf: fixture.manifestURL), before)
    }

    func testDryRunAndEscapingPathsDoNotMoveAnything() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let card = try fixture.write("do-not-touch", to: "card/DSC00001.JPG", insideRun: false)
        let dry = makeEntry(name: "DSC00001.JPG", tier: "T2", reason: "", path: "T2/DSC00001.JPG", dryRun: true, source: card.path)
        XCTAssertThrowsError(try CopiedPhotoMover.relocate(entry: dry, to: .t1, runFolder: fixture.runFolder)) { error in
            XCTAssertEqual(error as? PhotoMoveError, .dryRun)
        }

        let escape = makeEntry(name: "DSC00001.JPG", tier: "T2", reason: "", path: "../card/DSC00001.JPG", source: card.path)
        XCTAssertThrowsError(try CopiedPhotoMover.relocate(entry: escape, to: .t1, runFolder: fixture.runFolder)) { error in
            XCTAssertEqual(error as? PhotoMoveError, .unsafePath)
        }
        XCTAssertEqual(try Data(contentsOf: card), Data("do-not-touch".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1/DSC00001.JPG").path))

        let missing = makeEntry(name: "DSC00999.JPG", tier: "T2", reason: "", path: "T2/DSC00999.JPG")
        XCTAssertThrowsError(try CopiedPhotoMover.relocate(entry: missing, to: .t3, runFolder: fixture.runFolder)) { error in
            XCTAssertEqual(error as? PhotoMoveError, .missingFile)
        }
    }

    func testSymlinkOutOfTheRunFolderIsRefused() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let outside = fixture.root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let secret = outside.appendingPathComponent("DSC00001.JPG")
        try Data("secret".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(
            at: fixture.runFolder.appendingPathComponent("T2"),
            withDestinationURL: outside
        )
        let entry = makeEntry(name: "DSC00001.JPG", tier: "T2", reason: "", path: "T2/DSC00001.JPG")
        XCTAssertThrowsError(try CopiedPhotoMover.relocate(entry: entry, to: .t1, runFolder: fixture.runFolder)) { error in
            XCTAssertEqual(error as? PhotoMoveError, .unsafePath)
        }
        XCTAssertEqual(try Data(contentsOf: secret), Data("secret".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1/DSC00001.JPG").path))
    }

    func testDeleteRejectRemovesTheCopyUpdatesTheManifestAndResumeDoesNotRecopy() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let recorder = RecordingFileManager()
        let card = try fixture.write("card-original", to: "card/DCIM/DSC00007.JPG", insideRun: false)
        let copied = try fixture.write("copied-reject", to: "Rejects/Blur/DSC00007.JPG")
        let sibling = try fixture.write("keep-sibling", to: "Rejects/Exposure/DSC00008.JPG")
        let entry = makeEntry(
            name: "DSC00007.JPG",
            tier: "Reject",
            reason: "blur",
            path: "Rejects/Blur/DSC00007.JPG",
            grade: 12.5,
            source: "DCIM/DSC00007.JPG"
        )
        let siblingEntry = makeEntry(
            name: "DSC00008.JPG",
            tier: "Reject",
            reason: "exposure",
            path: "Rejects/Exposure/DSC00008.JPG",
            source: "DCIM/DSC00008.JPG"
        )
        try fixture.writeManifest([entry, siblingEntry])

        let deleted = try CopiedPhotoDeleter.deleteCopy(
            entry: entry,
            runFolder: fixture.runFolder,
            now: fixture.now,
            fileManager: recorder
        )
        XCTAssertEqual(deleted.destinationRelativePath, "")
        XCTAssertFalse(deleted.dryRun)
        XCTAssertEqual(deleted.tier, "Reject")
        XCTAssertEqual(deleted.primaryReason, "blur")
        XCTAssertEqual(deleted.grade, 12.5)
        XCTAssertEqual(deleted.key, entry.key)
        XCTAssertEqual(deleted.sourceRelativePath, "DCIM/DSC00007.JPG")
        XCTAssertTrue(deleted.secondaryReasons.contains(CopiedPhotoDeleter.copyDeletedMarker))
        XCTAssertEqual(deleted.processedAt, ISO8601DateFormatter().string(from: fixture.now))
        XCTAssertNil(ReviewCatalog.bucket(of: deleted))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copied.path))
        XCTAssertEqual(try Data(contentsOf: card), Data("card-original".utf8))
        XCTAssertEqual(try Data(contentsOf: sibling), Data("keep-sibling".utf8))
        let removedCopy = copied.standardizedFileURL.resolvingSymlinksInPath().path
        let runRoot = fixture.runFolder.standardizedFileURL.resolvingSymlinksInPath().path
        XCTAssertEqual(recorder.removed, [removedCopy])
        XCTAssertTrue(removedCopy.hasPrefix(runRoot + "/"))
        XCTAssertNotEqual(removedCopy, card.standardizedFileURL.resolvingSymlinksInPath().path)

        let store = try ManifestStore.load(from: fixture.manifestURL)
        let latest = try XCTUnwrap(store.latest[entry.key])
        XCTAssertEqual(latest.destinationRelativePath, "")
        XCTAssertFalse(latest.dryRun)
        XCTAssertEqual(latest.sourceRelativePath, "DCIM/DSC00007.JPG")
        XCTAssertTrue(store.shouldSkip(key: entry.key, dryRun: false))
        XCTAssertTrue(store.shouldSkip(key: siblingEntry.key, dryRun: false))
        let lines = try String(contentsOf: fixture.manifestURL, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines.count, 3)

        let counts = ReviewCatalog.counts(entries: store.entries)
        XCTAssertEqual(counts, TierCounts(t1: 0, t2: 0, t3: 0, rejects: 1))
        XCTAssertEqual(ReviewCatalog.photos(in: .rejects, entries: store.entries).map(\.copiedFilename), ["DSC00008.JPG"])
        XCTAssertEqual(ReviewCatalog.indexAfterRemoval(position: 0, remainingCount: counts.rejects), 0)
        XCTAssertNil(ReviewCatalog.indexAfterRemoval(position: 0, remainingCount: 0))
        XCTAssertEqual(ReviewCatalog.indexAfterRemoval(position: 4, remainingCount: 2), 1)

        // The same gate CullEngine uses before copyItem. A resume must not put the JPEG back.
        let resumeDestination = fixture.runFolder.appendingPathComponent("Rejects/Blur/DSC00007.JPG")
        if !store.shouldSkip(key: entry.key, dryRun: false) {
            try FileManager.default.copyItem(at: card, to: resumeDestination)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: resumeDestination.path))
        XCTAssertEqual(try Data(contentsOf: card), Data("card-original".utf8))

        let fresh = PhotoKey(filename: "DSC00999.JPG", dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 20)
        XCTAssertFalse(store.shouldSkip(key: fresh.value, dryRun: false))
    }

    func testDeleteRefusesTheCardSymlinksDryRunsAndKeepers() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let recorder = RecordingFileManager()
        let card = try fixture.write("do-not-touch", to: "card/DSC00001.JPG", insideRun: false)
        let keeper = try fixture.write("keeper", to: "T1/DSC00002.JPG")
        let blur = try fixture.write("blur-body", to: "Rejects/Blur/DSC00003.JPG")

        let dry = makeEntry(name: "DSC00001.JPG", tier: "Reject", reason: "blur", path: "Rejects/Blur/DSC00001.JPG", dryRun: true, source: card.path)
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: dry, runFolder: fixture.runFolder, fileManager: recorder)) { error in
            XCTAssertEqual(error as? PhotoDeleteError, .dryRun)
        }

        let escape = makeEntry(name: "DSC00001.JPG", tier: "Reject", reason: "blur", path: "../card/DSC00001.JPG", source: card.path)
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: escape, runFolder: fixture.runFolder, fileManager: recorder)) { error in
            XCTAssertEqual(error as? PhotoDeleteError, .unsafePath)
        }

        let absolute = makeEntry(name: "DSC00001.JPG", tier: "Reject", reason: "blur", path: card.path, source: card.path)
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: absolute, runFolder: fixture.runFolder, fileManager: recorder)) { error in
            XCTAssertEqual(error as? PhotoDeleteError, .unsafePath)
        }

        let keeperEntry = makeEntry(name: "DSC00002.JPG", tier: "T1", reason: "", path: "T1/DSC00002.JPG")
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: keeperEntry, runFolder: fixture.runFolder, fileManager: recorder)) { error in
            XCTAssertEqual(error as? PhotoDeleteError, .notAReject)
        }

        let missing = makeEntry(name: "DSC00999.JPG", tier: "Reject", reason: "blur", path: "Rejects/Blur/DSC00999.JPG")
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: missing, runFolder: fixture.runFolder, fileManager: recorder)) { error in
            XCTAssertEqual(error as? PhotoDeleteError, .missingFile)
        }

        let empty = makeEntry(name: "DSC00003.JPG", tier: "Reject", reason: "blur", path: "")
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: empty, runFolder: fixture.runFolder, fileManager: recorder)) { error in
            XCTAssertEqual(error as? PhotoDeleteError, .noCopiedFile)
        }

        try FileManager.default.createSymbolicLink(at: fixture.runFolder.appendingPathComponent("Rejects/FocusMiss"), withDestinationURL: card.deletingLastPathComponent())
        let linked = makeEntry(name: "DSC00001.JPG", tier: "Reject", reason: "focus_miss", path: "Rejects/FocusMiss/DSC00001.JPG", source: card.path)
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: linked, runFolder: fixture.runFolder, fileManager: recorder)) { error in
            XCTAssertEqual(error as? PhotoDeleteError, .unsafePath)
        }

        let leafLink = fixture.runFolder.appendingPathComponent("Rejects/Blur/linked.JPG")
        try FileManager.default.createSymbolicLink(at: leafLink, withDestinationURL: blur)
        let leaf = makeEntry(name: "linked.JPG", tier: "Reject", reason: "blur", path: "Rejects/Blur/linked.JPG", source: card.path)
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: leaf, runFolder: fixture.runFolder, fileManager: recorder)) { error in
            XCTAssertEqual(error as? PhotoDeleteError, .unsafePath)
        }

        XCTAssertTrue(recorder.removed.isEmpty)
        XCTAssertEqual(try Data(contentsOf: card), Data("do-not-touch".utf8))
        XCTAssertEqual(try Data(contentsOf: keeper), Data("keeper".utf8))
        XCTAssertEqual(try Data(contentsOf: blur), Data("blur-body".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: leafLink.path))
    }

    func testManifestFailureRestoresTheCopiedReject() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let copied = try fixture.write("still-here", to: "Rejects/NearMiss/DSC00011.JPG")
        try FileManager.default.createDirectory(at: fixture.manifestURL, withIntermediateDirectories: true)
        let entry = makeEntry(name: "DSC00011.JPG", tier: "Reject", reason: "near_miss", path: "Rejects/NearMiss/DSC00011.JPG")
        XCTAssertThrowsError(try CopiedPhotoDeleter.deleteCopy(entry: entry, runFolder: fixture.runFolder, now: fixture.now)) { error in
            guard case PhotoDeleteError.manifestFailed = error else {
                return XCTFail("Expected manifestFailed, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: copied), Data("still-here".utf8))
        XCTAssertThrowsError(try ManifestStore.load(from: fixture.manifestURL))
    }

    func testMovePickerTargetsAndIndexLabelsStayConsistentAfterAMove() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        _ = try fixture.write("a", to: "T2/B.JPG")
        _ = try fixture.write("b", to: "T2/A.JPG")
        let first = makeEntry(name: "B.JPG", tier: "T2", reason: "", path: "T2/B.JPG", grade: 10)
        let second = makeEntry(name: "A.JPG", tier: "T2", reason: "", path: "T2/A.JPG", grade: 20)
        try fixture.writeManifest([first, second])
        _ = try CopiedPhotoMover.relocate(entry: first, to: .t3, runFolder: fixture.runFolder)
        let store = try ManifestStore.load(from: fixture.manifestURL)
        let t2 = ReviewCatalog.photos(in: .t2, entries: store.entries)
        let t3 = ReviewCatalog.photos(in: .t3, entries: store.entries)
        XCTAssertEqual(t2.map(\.copiedFilename), ["A.JPG"])
        XCTAssertEqual(t3.map(\.copiedFilename), ["B.JPG"])
        XCTAssertEqual(ReviewCatalog.indexLabel(position: 0, count: t2.count), "1 of 1")
        XCTAssertEqual(ReviewCatalog.indexLabel(position: 2, count: 24), "3 of 24")
        XCTAssertEqual(ReviewCatalog.counts(entries: store.entries), TierCounts(t1: 0, t2: 1, t3: 1, rejects: 0))
    }

    private func makeEntry(
        name: String,
        tier: String,
        reason: String,
        path: String,
        grade: Double = 50,
        dryRun: Bool = false,
        source: String? = nil
    ) -> ManifestEntry {
        let sourcePath = source ?? "DCIM/100MSDCF/\(name)"
        let key = PhotoKey(filename: name, dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 20)
        return ManifestEntry(
            filename: name,
            dateTimeOriginal: key.dateTimeOriginal,
            fileSize: key.fileSize,
            key: key.value,
            sourceRelativePath: sourcePath,
            tier: tier,
            destinationRelativePath: path,
            grade: grade,
            primaryReason: reason,
            secondaryReasons: [],
            closenessToT3: 12,
            exposureDirection: "none",
            dryRun: dryRun,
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
                .appendingPathComponent("racecull-move-\(UUID().uuidString)", isDirectory: true)
            runFolder = root.appendingPathComponent("Race", isDirectory: true)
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
            if FileManager.default.fileExists(atPath: manifestURL.path) {
                try FileManager.default.removeItem(at: manifestURL)
            }
            let appender = try LineAppender(creatingAt: manifestURL)
            for entry in entries { try appender.append(entry) }
            try appender.close()
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
