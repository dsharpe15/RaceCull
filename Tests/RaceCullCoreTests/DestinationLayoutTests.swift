import XCTest
@testable import RaceCullCore

final class DestinationLayoutTests: XCTestCase {
    func testBlankEventNameIsFlatAndATypedNameIsOneSubfolder() {
        let root = URL(fileURLWithPath: "/tmp/CullMaster", isDirectory: true)
        XCTAssertNil(DestinationLayout.eventFolderName(" "))
        XCTAssertNil(DestinationLayout.eventFolderName("\n\t"))
        XCTAssertEqual(
            DestinationLayout.runFolder(in: root, eventName: "  ").standardizedFileURL.path,
            root.standardizedFileURL.path
        )
        XCTAssertEqual(DestinationLayout.eventFolderName("Philadelphia Marathon"), "Philadelphia-Marathon")
        let named = DestinationLayout.runFolder(in: root, eventName: "  Philadelphia Marathon  ")
        XCTAssertEqual(named.lastPathComponent, "Philadelphia-Marathon")
        XCTAssertEqual(named.deletingLastPathComponent().standardizedFileURL.path, root.standardizedFileURL.path)

        let flatLogs = RunFolderPaths.manifestURL(runFolder: root)
        XCTAssertEqual(flatLogs.lastPathComponent, DestinationLayout.manifestFileName)
        XCTAssertEqual(flatLogs.deletingLastPathComponent().lastPathComponent, "logs")
        let namedLogs = RunFolderPaths.manifestURL(runFolder: named)
        XCTAssertTrue(namedLogs.path.hasSuffix("Philadelphia-Marathon/logs/\(DestinationLayout.manifestFileName)"))
    }

    func testKeepMoveRejectAndDeleteWorkInFlatAndNamedFolders() throws {
        for eventName in ["", "Philadelphia Marathon"] {
            let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("racecull-layout-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let runFolder = DestinationLayout.runFolder(in: root, eventName: eventName)
            if eventName.isEmpty {
                XCTAssertEqual(runFolder.standardizedFileURL.path, root.standardizedFileURL.path)
            } else {
                XCTAssertEqual(runFolder.lastPathComponent, "Philadelphia-Marathon")
            }
            try FileManager.default.createDirectory(at: runFolder, withIntermediateDirectories: true)

            let keeper = runFolder.appendingPathComponent("T2").appendingPathComponent("DSC00001.JPG")
            try FileManager.default.createDirectory(at: keeper.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("keeper".utf8).write(to: keeper)
            let reject = runFolder.appendingPathComponent("Rejects/Blur/DSC00002.JPG")
            try FileManager.default.createDirectory(at: reject.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("reject".utf8).write(to: reject)

            let keepEntry = entry(name: "DSC00001.JPG", tier: "T2", reason: "", path: "T2/DSC00001.JPG")
            let rejectEntry = entry(name: "DSC00002.JPG", tier: "Reject", reason: "blur", path: "Rejects/Blur/DSC00002.JPG")
            let moved = try CopiedPhotoMover.relocate(entry: keepEntry, to: ReviewBucket.keepDestination, runFolder: runFolder)
            XCTAssertEqual(moved.destinationRelativePath, "T1Rescue/DSC00001.JPG")
            XCTAssertEqual(moved.tier, "T1Rescue")
            XCTAssertTrue(FileManager.default.fileExists(atPath: runFolder.appendingPathComponent("T1Rescue/DSC00001.JPG").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: keeper.path))

            let deleted = try CopiedPhotoDeleter.deleteCopy(entry: rejectEntry, runFolder: runFolder)
            XCTAssertEqual(deleted.destinationRelativePath, "")
            XCTAssertTrue(deleted.secondaryReasons.contains(CopiedPhotoDeleter.copyDeletedMarker))
            XCTAssertFalse(FileManager.default.fileExists(atPath: reject.path))
            XCTAssertEqual(try Data(contentsOf: runFolder.appendingPathComponent("T1Rescue/DSC00001.JPG")), Data("keeper".utf8))
        }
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
}
