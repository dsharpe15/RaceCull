import XCTest
@testable import RaceCullCore

final class LastCullTests: XCTestCase {
    func testSaveLoadAndRestoreOnlyFilesThatAreStillThere() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Philadelphia Marathon")
        let card = try CardFolders.create(in: race, number: 2)
        _ = try fixture.write("t1", to: "Philadelphia-Marathon/Card 2/T1/DSC00001.JPG")
        _ = try fixture.write("gone", to: "Philadelphia-Marathon/Card 2/T3/DSC00003.JPG")
        _ = try fixture.write("reject", to: "Philadelphia-Marathon/Card 2/Rejects/Blur/DSC00004.JPG")
        try fixture.writeManifest(card, entries: [
            entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG", dryRun: false),
            entry(name: "DSC00002.JPG", tier: "T2", reason: "", path: "T2/DSC00002.JPG", dryRun: false),
            entry(name: "DSC00003.JPG", tier: "T3", reason: "", path: "T3/DSC00003.JPG", dryRun: true),
            entry(name: "DSC00004.JPG", tier: "Reject", reason: "blur", path: "Rejects/Blur/DSC00004.JPG", dryRun: false),
            entry(name: "DSC00005.JPG", tier: "Reject", reason: "blur", path: "", dryRun: false)
        ])
        try FileManager.default.removeItem(at: card.appendingPathComponent("T3/DSC00003.JPG"))

        let restored = CullRestore.load(runFolder: card)
        XCTAssertTrue(restored.hasCopies)
        XCTAssertEqual(restored.counts, TierCounts(t1: 1, t2: 0, t3: 0, rejects: 1))
        XCTAssertEqual(restored.photos[.t1]?.map(\.copiedFilename), ["DSC00001.JPG"])
        XCTAssertEqual(restored.photos[.rejects]?.map(\.copiedFilename), ["DSC00004.JPG"])
        XCTAssertEqual(restored.photos[.t2], [])
        XCTAssertEqual(restored.photos[.t3], [])
        XCTAssertEqual(restored.photos[.t1Rescue], [])
        XCTAssertEqual(restored.urls[.t1]?.map(\.lastPathComponent), ["DSC00001.JPG"])
        XCTAssertEqual(restored.urls[.rejects]?.map(\.lastPathComponent), ["DSC00004.JPG"])

        let relative = try XCTUnwrap(CullPaths.relativePath(from: fixture.root, to: card))
        var record = LastCullRecord.empty
        record.hasOpenCull = true
        record.openRaceName = "Philadelphia Marathon"
        record.openCardFolderName = "Card 2"
        record.openCardNumber = 2
        record.openRelativeFolder = relative
        record.boundSourcePath = "/volumes/card-two"
        record.boundSourceLabel = "DCIM"
        record.boundRaceName = "Philadelphia Marathon"
        record.boundRelativeFolder = relative
        record.boundCardFolderName = "Card 2"
        record.boundCardNumber = 2
        XCTAssertEqual(record.showingTitle, "Philadelphia Marathon · Card 2")

        let store = fixture.root.appendingPathComponent("support", isDirectory: true)
        try LastCullStore.save(record, directory: store)
        let loaded = try XCTUnwrap(LastCullStore.load(directory: store))
        XCTAssertEqual(loaded, record)

        let reconciled = LastCullLibrary.reconcile(record: loaded, destinationRoot: fixture.root)
        XCTAssertEqual(reconciled.folder?.standardizedFileURL.path, card.standardizedFileURL.path)
        XCTAssertTrue(reconciled.record.hasOpenCull)
        XCTAssertEqual(reconciled.record.boundSourcePath, "/volumes/card-two")
        XCTAssertEqual(reconciled.record.openCardFolderName, "Card 2")

        try LastCullStore.clear(directory: store)
        XCTAssertNil(LastCullStore.load(directory: store))
    }

    func testClearRejectsKeepsTheCullAndAFullWipeMovesToTheOtherCard() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Philly")
        let card1 = try CardFolders.create(in: race, number: 1)
        let card2 = try CardFolders.create(in: race, number: 2)
        _ = try fixture.write("keep", to: "Philly/T1/DSC00008.JPG")
        _ = try fixture.write("one", to: "Philly/Card 1/T1/DSC00001.JPG")
        _ = try fixture.write("edited", to: "Philly/T1 Edited/DSC00001.JPG")
        _ = try fixture.write("reject", to: "Philly/Card 2/Rejects/Blur/DSC00002.JPG")
        _ = try fixture.write("two", to: "Philly/Card 2/T2/DSC00003.JPG")
        _ = try fixture.write("sd", to: "SD/DCIM/DSC00003.JPG")
        try fixture.writeManifest(card1, entries: [
            entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG", dryRun: false)
        ])
        try fixture.writeManifest(card2, entries: [
            entry(name: "DSC00002.JPG", tier: "Reject", reason: "blur", path: "Rejects/Blur/DSC00002.JPG", dryRun: false),
            entry(name: "DSC00003.JPG", tier: "T2", reason: "", path: "T2/DSC00003.JPG", dryRun: false)
        ])

        let card2Relative = try XCTUnwrap(CullPaths.relativePath(from: fixture.root, to: card2))
        var record = LastCullRecord.empty
        record.hasOpenCull = true
        record.openRaceName = "Philly"
        record.openCardFolderName = "Card 2"
        record.openCardNumber = 2
        record.openRelativeFolder = card2Relative
        record.boundSourcePath = "/volumes/card-two"
        record.boundRaceName = "Philly"
        record.boundRelativeFolder = card2Relative
        record.boundCardFolderName = "Card 2"
        record.boundCardNumber = 2

        let clear = ProductionCleaner.plan(scope: .rejects, runFolder: card2)
        _ = try ProductionCleaner.perform(clear, runFolder: card2, now: fixture.now)
        let afterClear = LastCullLibrary.reconcile(record: record, destinationRoot: fixture.root)
        XCTAssertEqual(afterClear.folder?.lastPathComponent, "Card 2")
        XCTAssertTrue(afterClear.record.hasOpenCull)
        XCTAssertEqual(afterClear.record.boundSourcePath, "/volumes/card-two")
        let counts = CullRestore.load(runFolder: card2).counts
        XCTAssertEqual(counts.t2, 1)
        XCTAssertEqual(counts.rejects, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.root.appendingPathComponent("Philly/T1 Edited/DSC00001.JPG")), Data("edited".utf8))
        XCTAssertEqual(try Data(contentsOf: fixture.root.appendingPathComponent("SD/DCIM/DSC00003.JPG")), Data("sd".utf8))

        let wipe = ProductionCleaner.plan(scope: .productionCopies, runFolder: card2)
        let result = try ProductionCleaner.perform(wipe, runFolder: card2, now: fixture.now)
        XCTAssertTrue(result.manifestReset)
        XCTAssertFalse(CullRestore.load(runFolder: card2).hasCopies)
        let afterWipe = LastCullLibrary.reconcile(record: record, destinationRoot: fixture.root)
        XCTAssertEqual(afterWipe.folder?.lastPathComponent, "Card 1")
        XCTAssertEqual(afterWipe.record.openCardFolderName, "Card 1")
        XCTAssertEqual(afterWipe.record.openCardNumber, 1)
        XCTAssertFalse(afterWipe.record.openIsLegacy)
        XCTAssertEqual(afterWipe.record.boundSourcePath, "/volumes/card-two")
        XCTAssertEqual(afterWipe.record.boundRelativeFolder, card2Relative)
        XCTAssertTrue(CullRestore.load(runFolder: card1).hasCopies)
        XCTAssertEqual(try Data(contentsOf: fixture.root.appendingPathComponent("Philly/T1/DSC00008.JPG")), Data("keep".utf8))

        let choices = LastCullLibrary.openableCards(in: race, destinationRoot: fixture.root)
        XCTAssertEqual(choices.map(\.name), ["Card 1"])
        XCTAssertEqual(LastCullLibrary.latestOpenable(in: race, destinationRoot: fixture.root)?.name, "Card 1")
    }

    func testARaceAlreadyOnDiskOpensWithoutASavedSession() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Philly")
        try FileManager.default.createDirectory(at: race.appendingPathComponent("T1", isDirectory: true), withIntermediateDirectories: true)
        _ = try fixture.write("old", to: "Philly/T1/DSC00001.JPG")
        try fixture.writeManifest(race, entries: [
            entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG", dryRun: false)
        ])
        let card3 = try CardFolders.create(in: race, number: 3)
        _ = try fixture.write("new", to: "Philly/Card 3/T2/DSC00003.JPG")
        try fixture.writeManifest(card3, entries: [
            entry(name: "DSC00003.JPG", tier: "T2", reason: "", path: "T2/DSC00003.JPG", dryRun: false)
        ])

        let opened = try XCTUnwrap(LastCullLibrary.recordOpeningLatest(
            raceName: "Philly",
            destinationRoot: fixture.root,
            usesDefaultDestination: true
        ))
        XCTAssertTrue(opened.hasOpenCull)
        XCTAssertEqual(opened.openCardFolderName, "Card 3")
        XCTAssertEqual(opened.openCardNumber, 3)
        XCTAssertEqual(opened.boundSourcePath, "")
        XCTAssertEqual(opened.showingTitle, "Philly · Card 3")
        XCTAssertNil(LastCullLibrary.recordOpeningLatest(
            raceName: "Philly",
            destinationRoot: fixture.root,
            usesDefaultDestination: true,
            existing: opened
        ))

        let legacyOnly = try Fixture()
        defer { legacyOnly.cleanup() }
        let boston = DestinationLayout.runFolder(in: legacyOnly.root, eventName: "Boston")
        _ = try legacyOnly.write("keep", to: "Boston/T2/DSC00002.JPG")
        try legacyOnly.writeManifest(boston, entries: [
            entry(name: "DSC00002.JPG", tier: "T2", reason: "", path: "T2/DSC00002.JPG", dryRun: false)
        ])
        let legacy = try XCTUnwrap(LastCullLibrary.recordOpeningLatest(
            raceName: "Boston",
            destinationRoot: legacyOnly.root,
            usesDefaultDestination: true
        ))
        XCTAssertTrue(legacy.openIsLegacy)
        XCTAssertEqual(legacy.openCardFolderName, "Card 1")
        XCTAssertNil(legacy.openCardNumber)
        XCTAssertEqual(legacy.showingTitle, "Boston · Card 1")
    }

    func testADeletedFolderClearsTheOpenCullAndDropsAMissingBinding() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Philly")
        let card = try CardFolders.create(in: race, number: 1)
        _ = try fixture.write("one", to: "Philly/Card 1/T1/DSC00001.JPG")
        try fixture.writeManifest(card, entries: [
            entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG", dryRun: false)
        ])
        let relative = try XCTUnwrap(CullPaths.relativePath(from: fixture.root, to: card))
        var record = LastCullRecord.empty
        record.hasOpenCull = true
        record.openRaceName = "Philly"
        record.openCardFolderName = "Card 1"
        record.openCardNumber = 1
        record.openRelativeFolder = relative
        record.boundSourcePath = "/volumes/card"
        record.boundRaceName = "Philly"
        record.boundRelativeFolder = relative
        record.boundCardNumber = 1

        try FileManager.default.removeItem(at: card)
        let reconciled = LastCullLibrary.reconcile(record: record, destinationRoot: fixture.root)
        XCTAssertNil(reconciled.folder)
        XCTAssertFalse(reconciled.record.hasOpenCull)
        XCTAssertEqual(reconciled.record.boundSourcePath, "")
        XCTAssertEqual(reconciled.record.openRelativeFolder, "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: race.path))
    }

    func testRestoreIgnoresSymlinksAndSnapshotReadsEachCardOnce() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Philly")
        let card1 = try CardFolders.create(in: race, number: 1)
        let card2 = try CardFolders.create(in: race, number: 2)
        let keeper = try fixture.write("keep", to: "Philly/Card 1/T1/DSC00001.JPG")
        _ = try fixture.write("two", to: "Philly/Card 2/T2/DSC00002.JPG")
        let outside = try fixture.write("outside", to: "outside/DSC00003.JPG")
        try FileManager.default.createSymbolicLink(
            at: card2.appendingPathComponent("T3/DSC00003.JPG"),
            withDestinationURL: outside
        )
        try fixture.writeManifest(card1, entries: [
            entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG", dryRun: false)
        ])
        try fixture.writeManifest(card2, entries: [
            entry(name: "DSC00002.JPG", tier: "T2", reason: "", path: "T2/DSC00002.JPG", dryRun: false),
            entry(name: "DSC00003.JPG", tier: "T3", reason: "", path: "T3/DSC00003.JPG", dryRun: false)
        ])

        let restored = CullRestore.load(runFolder: card2)
        XCTAssertEqual(restored.counts, TierCounts(t1: 0, t2: 1, t3: 0, rejects: 0))
        XCTAssertEqual(restored.photos[.t2]?.map(\.copiedFilename), ["DSC00002.JPG"])
        XCTAssertEqual(try Data(contentsOf: keeper), Data("keep".utf8))
        XCTAssertEqual(try Data(contentsOf: outside), Data("outside".utf8))

        let card2Relative = try XCTUnwrap(CullPaths.relativePath(from: fixture.root, to: card2))
        var record = LastCullRecord.empty
        record.hasOpenCull = true
        record.openRaceName = "Philly"
        record.openCardFolderName = "Card 2"
        record.openCardNumber = 2
        record.openRelativeFolder = card2Relative
        let snapshot = LastCullLibrary.loadOpenSnapshot(
            record: record,
            raceName: "Philly",
            openRoot: fixture.root,
            boundRoot: fixture.root,
            formRoot: fixture.root,
            usesDefaultDestination: true
        )
        XCTAssertEqual(snapshot.folder?.lastPathComponent, "Card 2")
        XCTAssertEqual(snapshot.cards.map(\.name), ["Card 1", "Card 2"])
        XCTAssertEqual(snapshot.restored.counts.t2, 1)
        XCTAssertEqual(snapshot.catalogs[card2Relative]?.counts.t2, 1)
        let card1Relative = try XCTUnwrap(CullPaths.relativePath(from: fixture.root, to: card1))
        XCTAssertEqual(snapshot.catalogs[card1Relative]?.counts.t1, 1)
        XCTAssertEqual(snapshot.fieldCounts.production, 1)
        XCTAssertFalse(snapshot.shouldClearStore)
    }

    func testLatestUnwipedCardWinsWhenTheSavedOneIsEmpty() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Philly")
        let card1 = try CardFolders.create(in: race, number: 1)
        let card3 = try CardFolders.create(in: race, number: 3)
        _ = try fixture.write("one", to: "Philly/Card 1/T1/DSC00001.JPG")
        _ = try fixture.write("three", to: "Philly/Card 3/T3/DSC00003.JPG")
        try fixture.writeManifest(card1, entries: [
            entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG", dryRun: false)
        ])
        try fixture.writeManifest(card3, entries: [
            entry(name: "DSC00003.JPG", tier: "T3", reason: "", path: "T3/DSC00003.JPG", dryRun: false)
        ])
        var record = LastCullRecord.empty
        record.hasOpenCull = true
        record.openRaceName = "Philly"
        record.openCardFolderName = "Card 2"
        record.openCardNumber = 2
        record.openRelativeFolder = "Philly/Card 2"
        let reconciled = LastCullLibrary.reconcile(record: record, destinationRoot: fixture.root)
        XCTAssertEqual(reconciled.record.openCardFolderName, "Card 3")
        XCTAssertEqual(reconciled.folder?.lastPathComponent, "Card 3")
        XCTAssertEqual(
            LastCullLibrary.openableCards(in: race, destinationRoot: fixture.root).map(\.name),
            ["Card 1", "Card 3"]
        )
    }

    func testOlderCullWithoutT1RescueStillOpensAndANewRescueFolderIsRestored() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let older = fixture.root.appendingPathComponent("Older-Race", isDirectory: true)
        try FileManager.default.createDirectory(at: older.appendingPathComponent("T1", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: older.appendingPathComponent("T2", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: older.appendingPathComponent("Rejects/Blur", isDirectory: true), withIntermediateDirectories: true)
        _ = try fixture.write("t1", to: "Older-Race/T1/DSC00001.JPG")
        try fixture.writeManifest(older, entries: [
            entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG", dryRun: false)
        ])
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.appendingPathComponent("T1Rescue").path))

        let olderRestored = CullRestore.load(runFolder: older)
        XCTAssertTrue(olderRestored.hasCopies)
        XCTAssertEqual(olderRestored.counts, TierCounts(t1: 1, t1Rescue: 0, t2: 0, t3: 0, rejects: 0))
        XCTAssertEqual(olderRestored.photos[.t1Rescue], [])

        _ = try fixture.write("rescued", to: "Older-Race/T1Rescue/DSC00009.JPG")
        try fixture.writeManifest(older, entries: [
            entry(name: "DSC00009.JPG", tier: "T1Rescue", reason: "", path: "T1Rescue/DSC00009.JPG", dryRun: false)
        ])
        let withRescue = CullRestore.load(runFolder: older)
        XCTAssertEqual(withRescue.counts.t1, 1)
        XCTAssertEqual(withRescue.counts.t1Rescue, 1)
        XCTAssertEqual(withRescue.photos[.t1Rescue]?.map(\.copiedFilename), ["DSC00009.JPG"])
        XCTAssertEqual(ReviewCatalog.bucket(of: withRescue.photos[.t1Rescue]![0].entry), .t1Rescue)
    }

    private func entry(
        name: String,
        tier: String,
        reason: String,
        path: String,
        dryRun: Bool
    ) -> ManifestEntry {
        let key = PhotoKey(filename: name, dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 20)
        return ManifestEntry(
            filename: name,
            dateTimeOriginal: key.dateTimeOriginal,
            fileSize: key.fileSize,
            key: key.value,
            sourceRelativePath: "DCIM/\(name)",
            tier: tier,
            destinationRelativePath: path,
            grade: 55,
            primaryReason: reason,
            secondaryReasons: [],
            closenessToT3: 12,
            exposureDirection: "none",
            dryRun: dryRun,
            processedAt: "2024-11-24T14:15:32Z"
        )
    }

    private struct Fixture {
        let root: URL
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("racecull-last-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func write(_ body: String, to relative: String) throws -> URL {
            let parts = relative.split(separator: "/").map(String.init)
            var url = root
            for part in parts.dropLast() {
                url.appendPathComponent(part, isDirectory: true)
            }
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            url.appendPathComponent(parts.last ?? "file")
            try Data(body.utf8).write(to: url)
            return url
        }

        func writeManifest(_ folder: URL, entries: [ManifestEntry]) throws {
            let appender = try LineAppender(creatingAt: RunFolderPaths.manifestURL(runFolder: folder))
            for entry in entries { try appender.append(entry) }
            try appender.close()
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
