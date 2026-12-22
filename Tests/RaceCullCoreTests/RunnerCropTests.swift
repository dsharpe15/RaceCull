import XCTest
@testable import RaceCullCore

final class RunnerCropTests: XCTestCase {
    func testCropKeepsPortraitAspectAndStaysInsideThePhoto() {
        let image = PixelSize(width: 6000, height: 4000)
        let face = NormRect(x: 0.40, y: 0.42, width: 0.08, height: 0.12)
        let crop = RunnerCrop.frame(face: face, image: image)
        XCTAssertGreaterThan(crop.width, 0)
        XCTAssertGreaterThan(crop.height, 0)
        XCTAssertGreaterThanOrEqual(crop.x, 0)
        XCTAssertGreaterThanOrEqual(crop.y, 0)
        XCTAssertLessThanOrEqual(crop.maxX, 1.0001)
        XCTAssertLessThanOrEqual(crop.maxY, 1.0001)

        let pixels = RunnerCrop.outputSize(crop: crop, image: image)
        let ratio = Double(pixels.width) / Double(pixels.height)
        XCTAssertEqual(ratio, RunnerCrop.aspectRatio, accuracy: 0.03)
        XCTAssertLessThan(pixels.width, pixels.height)
    }

    func testHeadroomAndBibStayAroundTheFace() {
        let image = PixelSize(width: 6000, height: 4000)
        let face = NormRect(x: 0.44, y: 0.48, width: 0.07, height: 0.11)
        let crop = RunnerCrop.frame(face: face, image: image)
        XCTAssertLessThanOrEqual(crop.x, face.x)
        XCTAssertGreaterThanOrEqual(crop.maxX, face.maxX)
        XCTAssertGreaterThan(crop.maxY, face.maxY, "headroom above the face")
        XCTAssertLessThan(crop.y, face.y, "chest and bib below the face")
        XCTAssertTrue(crop.contains(x: face.x + face.width / 2, y: face.y + face.height / 2))
    }

    func testCropNearTheEdgeIsClampedInsideThePhoto() {
        let image = PixelSize(width: 4000, height: 6000)
        let face = NormRect(x: 0.01, y: 0.86, width: 0.10, height: 0.12)
        let crop = RunnerCrop.frame(face: face, image: image)
        XCTAssertGreaterThanOrEqual(crop.x, 0)
        XCTAssertGreaterThanOrEqual(crop.y, 0)
        XCTAssertLessThanOrEqual(crop.maxX, 1.0001)
        XCTAssertLessThanOrEqual(crop.maxY, 1.0001)
        let nudged = RunnerCrop.nudged(crop, dx: -0.4, dy: 0.4)
        XCTAssertGreaterThanOrEqual(nudged.x, 0)
        XCTAssertLessThanOrEqual(nudged.maxY, 1.0001)
        let resized = RunnerCrop.resized(crop, scale: 1.8, image: image)
        XCTAssertGreaterThanOrEqual(resized.x, 0)
        XCTAssertLessThanOrEqual(resized.maxX, 1.0001)
        XCTAssertLessThanOrEqual(resized.maxY, 1.0001)
    }

    func testCropFilenamesIncrementWithoutOverwriting() {
        var used: Set<String> = ["DSC00001.JPG"]
        let first = RunnerCrop.nextFilename(original: "DSC00001.JPG", used: used)
        XCTAssertEqual(first, "DSC00001_crop1.JPG")
        used.insert(first)
        used.insert("dsc00001_crop2.jpg")
        let third = RunnerCrop.nextFilename(original: "DSC00001.JPG", used: used)
        XCTAssertEqual(third, "DSC00001_crop3.JPG")
        XCTAssertFalse(used.contains(third))
    }

    func testSmallCropWarningUsesShortEdgeAndMegapixels() {
        XCTAssertTrue(RunnerCrop.isSmall(PixelSize(width: 800, height: 1200)))
        XCTAssertTrue(RunnerCrop.isSmall(PixelSize(width: 1400, height: 1600)))
        XCTAssertFalse(RunnerCrop.isSmall(PixelSize(width: 2000, height: 3000)))
        XCTAssertEqual(
            RunnerCrop.warning(for: PixelSize(width: 900, height: 1350)),
            "Small crop — may look soft if printed"
        )
        XCTAssertNil(RunnerCrop.warning(for: PixelSize(width: 2000, height: 3000)))
    }

    func testSavingACropWritesANewFileAndLeavesTheOriginalCopy() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let original = try fixture.write("original-copy", to: "T1/DSC00001.JPG")
        let card = try fixture.write("card-original", to: "card/DCIM/DSC00001.JPG", insideRun: false)
        let entry = fixture.entry(name: "DSC00001.JPG", path: "T1/DSC00001.JPG")
        try fixture.writeManifest([entry])

        let first = try CopiedPhotoCropper.save(
            jpegData: Data("crop-one".utf8),
            from: entry,
            runFolder: fixture.runFolder,
            now: fixture.now
        )
        XCTAssertEqual(first.destinationRelativePath, "T1Rescue/DSC00001_crop1.JPG")
        XCTAssertEqual(first.filename, "DSC00001_crop1.JPG")
        XCTAssertEqual(first.tier, "T1Rescue")
        XCTAssertEqual(try Data(contentsOf: original), Data("original-copy".utf8))
        XCTAssertEqual(try Data(contentsOf: card), Data("card-original".utf8))
        XCTAssertEqual(
            try Data(contentsOf: fixture.runFolder.appendingPathComponent("T1Rescue/DSC00001_crop1.JPG")),
            Data("crop-one".utf8)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1/DSC00001.JPG").path))

        let second = try CopiedPhotoCropper.save(
            jpegData: Data("crop-two".utf8),
            from: entry,
            runFolder: fixture.runFolder,
            now: fixture.now
        )
        XCTAssertEqual(second.destinationRelativePath, "T1Rescue/DSC00001_crop2.JPG")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1Rescue/DSC00001_crop1.JPG").path))

        let store = try ManifestStore.load(from: fixture.manifestURL)
        XCTAssertEqual(store.latest.count, 3)
        let restored = CullRestore.load(runFolder: fixture.runFolder)
        XCTAssertEqual(restored.counts.t1, 1)
        XCTAssertEqual(restored.counts.t1Rescue, 2)
    }

    func testSavingACropFromT2WritesIntoT1RescueAndLeavesTheT2Copy() throws {
        try assertCropSavesIntoT1Rescue(
            sourcePath: "T2/DSC00002.JPG",
            sourceBody: "t2-original",
            tier: "T2",
            reason: "",
            expectedCounts: TierCounts(t1: 0, t1Rescue: 1, t2: 1, t3: 0, rejects: 0)
        )
    }

    func testSavingACropFromT3WritesIntoT1RescueAndLeavesTheT3Copy() throws {
        try assertCropSavesIntoT1Rescue(
            sourcePath: "T3/DSC00003.JPG",
            sourceBody: "t3-original",
            tier: "T3",
            reason: "",
            expectedCounts: TierCounts(t1: 0, t1Rescue: 1, t2: 0, t3: 1, rejects: 0)
        )
    }

    func testSavingACropFromRejectsWritesIntoT1RescueAndLeavesTheRejectCopy() throws {
        try assertCropSavesIntoT1Rescue(
            sourcePath: "Rejects/Blur/DSC00004.JPG",
            sourceBody: "reject-original",
            tier: "Reject",
            reason: "blur",
            expectedCounts: TierCounts(t1: 0, t1Rescue: 1, t2: 0, t3: 0, rejects: 1)
        )
    }

    func testCropFromT2UsesTheNextFreeT1RescueCropName() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        _ = try fixture.write("already-t1", to: "T1/DSC00002.JPG")
        _ = try fixture.write("earlier-crop", to: "T1Rescue/DSC00002_crop1.JPG")
        let original = try fixture.write("t2-original", to: "T2/DSC00002.JPG")
        let entry = fixture.entry(name: "DSC00002.JPG", path: "T2/DSC00002.JPG", tier: "T2")
        try fixture.writeManifest([entry])

        let saved = try CopiedPhotoCropper.save(
            jpegData: Data("crop-from-t2".utf8),
            from: entry,
            runFolder: fixture.runFolder,
            now: fixture.now
        )
        XCTAssertEqual(saved.destinationRelativePath, "T1Rescue/DSC00002_crop2.JPG")
        XCTAssertEqual(try Data(contentsOf: original), Data("t2-original".utf8))
        XCTAssertEqual(
            try Data(contentsOf: fixture.runFolder.appendingPathComponent("T1/DSC00002.JPG")),
            Data("already-t1".utf8)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T2/DSC00002_crop1.JPG").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.runFolder.appendingPathComponent("T1/DSC00002_crop2.JPG").path))
    }

    private func assertCropSavesIntoT1Rescue(
        sourcePath: String,
        sourceBody: String,
        tier: String,
        reason: String,
        expectedCounts: TierCounts
    ) throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let original = try fixture.write(sourceBody, to: sourcePath)
        let cardName = (sourcePath as NSString).lastPathComponent
        let card = try fixture.write("card-original", to: "card/DCIM/\(cardName)", insideRun: false)
        let entry = fixture.entry(name: cardName, path: sourcePath, tier: tier, reason: reason)
        try fixture.writeManifest([entry])

        let saved = try CopiedPhotoCropper.save(
            jpegData: Data("crop-bytes".utf8),
            from: entry,
            runFolder: fixture.runFolder,
            now: fixture.now
        )
        let cropName = ((cardName as NSString).deletingPathExtension) + "_crop1." + (cardName as NSString).pathExtension
        XCTAssertEqual(saved.destinationRelativePath, "T1Rescue/\(cropName)")
        XCTAssertEqual(saved.filename, cropName)
        XCTAssertEqual(saved.tier, "T1Rescue")
        XCTAssertEqual(saved.primaryReason, "")
        XCTAssertEqual(saved.secondaryReasons, [])
        XCTAssertEqual(ReviewCatalog.bucket(of: saved), .t1Rescue)
        XCTAssertEqual(try Data(contentsOf: original), Data(sourceBody.utf8))
        XCTAssertEqual(try Data(contentsOf: card), Data("card-original".utf8))
        XCTAssertEqual(
            try Data(contentsOf: fixture.runFolder.appendingPathComponent("T1Rescue/\(cropName)")),
            Data("crop-bytes".utf8)
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: fixture.runFolder.appendingPathComponent(
                    ((sourcePath as NSString).deletingLastPathComponent) + "/\(cropName)"
                ).path
            )
        )

        let store = try ManifestStore.load(from: fixture.manifestURL)
        XCTAssertEqual(store.latest[entry.key]?.destinationRelativePath, sourcePath)
        XCTAssertEqual(store.latest[saved.key]?.tier, "T1Rescue")
        let restored = CullRestore.load(runFolder: fixture.runFolder)
        XCTAssertEqual(restored.counts, expectedCounts)
        XCTAssertEqual(ReviewCatalog.photos(in: .t1Rescue, entries: store.entries).map(\.copiedFilename), [cropName])
    }

    private struct Fixture {
        let root: URL
        let runFolder: URL
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var manifestURL: URL { RunFolderPaths.manifestURL(runFolder: runFolder) }

        init() throws {
            root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("racecull-crop-\(UUID().uuidString)", isDirectory: true)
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
            let appender = try LineAppender(creatingAt: manifestURL)
            for entry in entries { try appender.append(entry) }
            try appender.close()
        }

        func entry(name: String, path: String, tier: String = "T1", reason: String = "") -> ManifestEntry {
            let key = PhotoKey(filename: name, dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 20)
            return ManifestEntry(
                filename: name,
                dateTimeOriginal: key.dateTimeOriginal,
                fileSize: key.fileSize,
                key: key.value,
                sourceRelativePath: "DCIM/\(name)",
                tier: tier,
                destinationRelativePath: path,
                grade: 91,
                primaryReason: reason,
                secondaryReasons: [],
                closenessToT3: 100,
                exposureDirection: "none",
                dryRun: false,
                processedAt: "2024-11-24T14:15:32Z"
            )
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
