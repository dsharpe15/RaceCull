import XCTest
@testable import RaceCullCore

final class CardFolderTests: XCTestCase {
    func testCardNamesAndPromptCopy() {
        XCTAssertEqual(CardFolders.displayName(number: 1), "Card 1")
        XCTAssertEqual(CardFolders.displayName(number: 2), "Card 2")
        XCTAssertEqual(CardFolders.number(fromFolderName: "Card 1"), 1)
        XCTAssertEqual(CardFolders.number(fromFolderName: "card 12"), 12)
        XCTAssertEqual(CardFolders.number(fromFolderName: "  Card 3  "), 3)
        XCTAssertNil(CardFolders.number(fromFolderName: "Card1"))
        XCTAssertNil(CardFolders.number(fromFolderName: "Card 0"))
        XCTAssertNil(CardFolders.number(fromFolderName: "Card 01"))
        XCTAssertNil(CardFolders.number(fromFolderName: "Card"))
        XCTAssertNil(CardFolders.number(fromFolderName: "T1"))
        XCTAssertNil(CardFolders.number(fromFolderName: "T1 Edited"))

        let prompt = CardFolders.prompt(raceName: "  Philadelphia Marathon  ", nextNumber: 2)
        XCTAssertEqual(prompt.title, "New card for Philadelphia Marathon?")
        XCTAssertEqual(prompt.message, "Create Card 2 folders?")
        XCTAssertEqual(prompt.confirmTitle, "Create Card 2")
        XCTAssertEqual(prompt.cancelTitle, "Cancel")
        XCTAssertEqual(prompt.nextNumber, 2)
        let spoken = "\(prompt.title) \(prompt.message) \(prompt.confirmTitle) \(prompt.cancelTitle)"
        XCTAssertFalse(spoken.localizedCaseInsensitiveContains("manifest"))
        XCTAssertFalse(spoken.localizedCaseInsensitiveContains("directory"))
        XCTAssertFalse(spoken.localizedCaseInsensitiveContains("path"))
    }

    func testFirstCardIsAutomaticAndTheNextCardAsks() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Philadelphia Marathon")
        let sourceA = "/volumes/Untitled/DCIM"
        let sourceB = "/volumes/Untitled-2/DCIM"

        let first = CardFolders.decidePick(
            raceName: "Philadelphia Marathon",
            raceFolder: race,
            newSourcePath: sourceA,
            boundSourcePath: "",
            boundRaceName: "",
            boundRelativeFolder: "",
            boundIsLegacy: false,
            destinationRoot: fixture.root
        )
        XCTAssertEqual(first, .automaticFirstCard)

        let placement = CardFolders.placementForRun(
            raceName: "Philadelphia Marathon",
            destinationRoot: fixture.root,
            sourcePath: sourceA,
            boundSourcePath: "",
            boundRaceName: "",
            boundRelativeFolder: "",
            boundIsLegacy: false,
            approvedNumber: nil
        )
        guard case .ready(let card) = placement else {
            return XCTFail("Expected Card 1")
        }
        XCTAssertEqual(card.name, "Card 1")
        XCTAssertEqual(card.number, 1)
        XCTAssertFalse(card.isLegacy)
        XCTAssertEqual(
            CardFolders.plannedCardName(
                raceName: "Philadelphia Marathon",
                destinationRoot: fixture.root,
                sourcePath: sourceA,
                boundSourcePath: "",
                boundRaceName: "",
                boundRelativeFolder: "",
                boundIsLegacy: false,
                approvedNumber: nil
            ),
            "Card 1"
        )

        let created = try CardFolders.create(in: race, number: 1)
        XCTAssertEqual(created.lastPathComponent, "Card 1")
        for name in ["T1", "T1Rescue", "T2", "T3", "Rejects"] {
            var isDirectory: ObjCBool = false
            let url = created.appendingPathComponent(name, isDirectory: true)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory))
            XCTAssertTrue(isDirectory.boolValue)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: created.appendingPathComponent("T1 Edited").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: race.appendingPathComponent("T1 Edited").path))

        let relative = try XCTUnwrap(CullPaths.relativePath(from: fixture.root, to: created))
        XCTAssertEqual(relative, "Philadelphia-Marathon/Card 1")
        let again = CardFolders.decidePick(
            raceName: "Philadelphia Marathon",
            raceFolder: race,
            newSourcePath: sourceA,
            boundSourcePath: sourceA,
            boundRaceName: "Philadelphia Marathon",
            boundRelativeFolder: relative,
            boundIsLegacy: false,
            destinationRoot: fixture.root
        )
        guard case .resume(let same) = again else {
            return XCTFail("Expected to stay on Card 1")
        }
        XCTAssertEqual(same.number, 1)
        XCTAssertEqual(same.url.standardizedFileURL.path, created.standardizedFileURL.path)

        let next = CardFolders.decidePick(
            raceName: "Philadelphia Marathon",
            raceFolder: race,
            newSourcePath: sourceB,
            boundSourcePath: sourceA,
            boundRaceName: "Philadelphia Marathon",
            boundRelativeFolder: relative,
            boundIsLegacy: false,
            destinationRoot: fixture.root
        )
        guard case .confirmNext(let prompt) = next else {
            return XCTFail("Expected a prompt for Card 2")
        }
        XCTAssertEqual(prompt.title, "New card for Philadelphia Marathon?")
        XCTAssertEqual(prompt.message, "Create Card 2 folders?")
        XCTAssertEqual(prompt.nextNumber, 2)

        let blocked = CardFolders.placementForRun(
            raceName: "Philadelphia Marathon",
            destinationRoot: fixture.root,
            sourcePath: sourceB,
            boundSourcePath: sourceA,
            boundRaceName: "Philadelphia Marathon",
            boundRelativeFolder: relative,
            boundIsLegacy: false,
            approvedNumber: nil
        )
        guard case .needsConfirmation(let blockedPrompt) = blocked else {
            return XCTFail("Start must ask before mixing a new card into Card 1")
        }
        XCTAssertEqual(blockedPrompt.nextNumber, 2)

        let approved = CardFolders.placementForRun(
            raceName: "Philadelphia Marathon",
            destinationRoot: fixture.root,
            sourcePath: sourceB,
            boundSourcePath: sourceA,
            boundRaceName: "Philadelphia Marathon",
            boundRelativeFolder: relative,
            boundIsLegacy: false,
            approvedNumber: 2
        )
        guard case .ready(let card2) = approved else {
            return XCTFail("Expected Card 2 after confirm")
        }
        XCTAssertEqual(card2.name, "Card 2")
        let card2URL = try CardFolders.create(in: race, number: 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: created.appendingPathComponent("T1").path))
        XCTAssertNotEqual(card2URL.standardizedFileURL.path, created.standardizedFileURL.path)
        XCTAssertEqual(CardFolders.nextNumber(in: race), 3)
    }

    func testLegacySingleFolderStaysPutAndANewCardIsSeparate() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Boston Marathon")
        let legacyPhoto = try fixture.write("keeper", to: "Boston-Marathon/T1/DSC00001.JPG")
        let edited = try fixture.write("edited", to: "Boston-Marathon/T1 Edited/DSC00001.JPG")
        XCTAssertTrue(CardFolders.hasLegacyLayout(in: race))
        XCTAssertEqual(CardFolders.nextNumber(in: race), 2)
        let listed = CardFolders.list(in: race)
        XCTAssertEqual(listed.count, 1)
        XCTAssertTrue(listed[0].isLegacy)
        XCTAssertEqual(listed[0].name, "Card 1")
        XCTAssertEqual(listed[0].url.standardizedFileURL.path, race.standardizedFileURL.path)

        let relative = try XCTUnwrap(CullPaths.relativePath(from: fixture.root, to: race))
        let resume = CardFolders.decidePick(
            raceName: "Boston Marathon",
            raceFolder: race,
            newSourcePath: "/cards/one",
            boundSourcePath: "/cards/one",
            boundRaceName: "Boston Marathon",
            boundRelativeFolder: relative,
            boundIsLegacy: true,
            destinationRoot: fixture.root
        )
        guard case .resume(let info) = resume else {
            return XCTFail("Expected the original folder")
        }
        XCTAssertTrue(info.isLegacy)
        XCTAssertEqual(info.url.standardizedFileURL.path, race.standardizedFileURL.path)

        let prompt = CardFolders.decidePick(
            raceName: "Boston Marathon",
            raceFolder: race,
            newSourcePath: "/cards/two",
            boundSourcePath: "/cards/one",
            boundRaceName: "Boston Marathon",
            boundRelativeFolder: relative,
            boundIsLegacy: true,
            destinationRoot: fixture.root
        )
        guard case .confirmNext(let ask) = prompt else {
            return XCTFail("Expected Card 2 prompt")
        }
        XCTAssertEqual(ask.nextNumber, 2)
        XCTAssertEqual(ask.message, "Create Card 2 folders?")

        let card2 = try CardFolders.create(in: race, number: 2)
        XCTAssertEqual(try Data(contentsOf: legacyPhoto), Data("keeper".utf8))
        XCTAssertEqual(try Data(contentsOf: edited), Data("edited".utf8))
        XCTAssertFalse(card2.standardizedFileURL.path.hasPrefix(edited.deletingLastPathComponent().standardizedFileURL.path))

        let blank = CardFolders.placementForRun(
            raceName: "  ",
            destinationRoot: fixture.root,
            sourcePath: "/cards/two",
            boundSourcePath: "",
            boundRaceName: "",
            boundRelativeFolder: "",
            boundIsLegacy: false,
            approvedNumber: nil
        )
        guard case .flat(let flat) = blank else {
            return XCTFail("A blank race name stays flat")
        }
        XCTAssertEqual(flat.standardizedFileURL.path, fixture.root.standardizedFileURL.path)
        XCTAssertNil(CullPaths.resolve(root: fixture.root, relativeFolder: "../secret"))
        XCTAssertNil(CullPaths.relativePath(from: fixture.root, to: fixture.root.deletingLastPathComponent()))
    }

    func testTwoCardsStayApartWhenRejectsOrProductionCopiesAreCleared() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let race = DestinationLayout.runFolder(in: fixture.root, eventName: "Philly")
        let card1 = try CardFolders.create(in: race, number: 1)
        let card2 = try CardFolders.create(in: race, number: 2)
        let keeper = try writeJPEG("one", at: card1.appendingPathComponent("T1/DSC00001.JPG"))
        let reject = try writeJPEG("reject", at: card2.appendingPathComponent("Rejects/Blur/DSC00002.JPG"))
        let second = try writeJPEG("two", at: card2.appendingPathComponent("T2/DSC00003.JPG"))
        let edited = try writeJPEG("leave-me", at: race.appendingPathComponent("T1 Edited/DSC00009.JPG"))
        let outsideEdited = try writeJPEG("outside", at: card2.appendingPathComponent("T1 Edited/DSC00010.JPG"))
        let cardFile = try writeJPEG("card", at: fixture.root.appendingPathComponent("SD/DCIM/DSC00002.JPG"))
        try writeManifest(card2, entries: [
            entry(name: "DSC00002.JPG", tier: "Reject", reason: "blur", path: "Rejects/Blur/DSC00002.JPG"),
            entry(name: "DSC00003.JPG", tier: "T2", reason: "", path: "T2/DSC00003.JPG")
        ])
        try writeManifest(card1, entries: [
            entry(name: "DSC00001.JPG", tier: "T1", reason: "", path: "T1/DSC00001.JPG")
        ])

        let rejects = ProductionCleaner.plan(scope: .rejects, runFolder: card2)
        XCTAssertEqual(rejects.files.map(\.relativePath), ["Rejects/Blur/DSC00002.JPG"])
        _ = try ProductionCleaner.perform(rejects, runFolder: card2, now: fixture.now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reject.path))
        XCTAssertEqual(try Data(contentsOf: keeper), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("two".utf8))
        XCTAssertEqual(try Data(contentsOf: edited), Data("leave-me".utf8))
        XCTAssertEqual(try Data(contentsOf: outsideEdited), Data("outside".utf8))
        XCTAssertEqual(try Data(contentsOf: cardFile), Data("card".utf8))

        let afterRejects = CullRestore.load(runFolder: card2)
        XCTAssertEqual(afterRejects.counts, TierCounts(t1: 0, t2: 1, t3: 0, rejects: 0))
        XCTAssertTrue(afterRejects.hasCopies)
        XCTAssertEqual(afterRejects.photos[.t2]?.map(\.copiedFilename), ["DSC00003.JPG"])
        XCTAssertTrue(LastCullLibrary.stillOpenAfterCleanup(runFolder: card2))

        let wipe = ProductionCleaner.plan(scope: .productionCopies, runFolder: card2)
        XCTAssertEqual(wipe.files.map(\.relativePath), ["T2/DSC00003.JPG"])
        let wiped = try ProductionCleaner.perform(wipe, runFolder: card2, now: fixture.now)
        XCTAssertTrue(wiped.manifestReset)
        XCTAssertFalse(LastCullLibrary.stillOpenAfterCleanup(runFolder: card2))
        XCTAssertEqual(try Data(contentsOf: keeper), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: edited), Data("leave-me".utf8))
        XCTAssertEqual(try Data(contentsOf: cardFile), Data("card".utf8))
        XCTAssertTrue(CullRestore.load(runFolder: card1).hasCopies)
    }

    private func writeJPEG(_ body: String, at url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(body.utf8).write(to: url)
        return url
    }

    private func writeManifest(_ folder: URL, entries: [ManifestEntry]) throws {
        let appender = try LineAppender(creatingAt: RunFolderPaths.manifestURL(runFolder: folder))
        for entry in entries { try appender.append(entry) }
        try appender.close()
    }

    private func entry(name: String, tier: String, reason: String, path: String) -> ManifestEntry {
        let key = PhotoKey(filename: name, dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 20)
        return ManifestEntry(
            filename: name,
            dateTimeOriginal: key.dateTimeOriginal,
            fileSize: key.fileSize,
            key: key.value,
            sourceRelativePath: "DCIM/\(name)",
            tier: tier,
            destinationRelativePath: path,
            grade: 40,
            primaryReason: reason,
            secondaryReasons: [],
            closenessToT3: 10,
            exposureDirection: "none",
            dryRun: false,
            processedAt: "2024-11-24T14:15:32Z"
        )
    }

    private struct Fixture {
        let root: URL
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("racecull-cards-\(UUID().uuidString)", isDirectory: true)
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

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
