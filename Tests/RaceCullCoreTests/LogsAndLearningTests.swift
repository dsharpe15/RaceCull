import XCTest
@testable import RaceCullCore

final class LogsAndLearningTests: XCTestCase {
    func testPhotoKeyUsesNameDateAndSize() {
        let first = PhotoKey(filename: "DSC00001.JPG", dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 10_000_000)
        let sameNameNewCard = PhotoKey(filename: "DSC00001.JPG", dateTimeOriginal: "2025:04:02 08:01:00", fileSize: 10_000_000)
        let sameNameDifferentBytes = PhotoKey(filename: "DSC00001.JPG", dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 10_000_001)
        XCTAssertNotEqual(first.value, sameNameNewCard.value)
        XCTAssertNotEqual(first.value, sameNameDifferentBytes.value)
        XCTAssertEqual(first.value, PhotoKey(filename: "DSC00001.JPG", dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 10_000_000).value)
        XCTAssertTrue(first.value.contains("DSC00001.JPG"))
        XCTAssertTrue(first.value.contains("2024:11:24 09:15:32"))
        XCTAssertTrue(first.value.contains("10000000"))
    }

    func testManifestSkipsRealWorkAndRetriesDryRunOnARealPass() throws {
        let url = try makeTemp("manifest.jsonl")
        defer { removeTemp(url) }
        var store = ManifestStore()
        let key = PhotoKey(filename: "DSC00001.JPG", dateTimeOriginal: "2024:11:24 09:15:32", fileSize: 20)
        let dry = sampleEntry(key: key, dryRun: true)
        let appender = try LineAppender(creatingAt: url)
        try appender.append(dry)
        try appender.append("{not json")
        try appender.close()

        store = try ManifestStore.load(from: url)
        XCTAssertEqual(store.latest.count, 1)
        XCTAssertTrue(store.shouldSkip(key: key.value, dryRun: true))
        XCTAssertFalse(store.shouldSkip(key: key.value, dryRun: false))

        let real = sampleEntry(key: key, dryRun: false, tier: "T1")
        let again = try LineAppender(creatingAt: url)
        try again.append(real)
        try again.close()
        store = try ManifestStore.load(from: url)
        XCTAssertEqual(store.latest[key.value]?.tier, "T1")
        XCTAssertTrue(store.shouldSkip(key: key.value, dryRun: false))
        XCTAssertFalse(store.shouldSkip(key: "missing", dryRun: false))
    }

    func testCopyNameCollisionNeverOverwrites() {
        var used: Set<String> = ["DSC00001.JPG"]
        let first = DestinationLayout.uniqueFilename(preferred: "DSC00001.JPG", used: used)
        XCTAssertEqual(first, "DSC00001_2.JPG")
        used.insert(first)
        used.insert("dsc00001_3.jpg")
        let second = DestinationLayout.uniqueFilename(preferred: "DSC00001.JPG", used: used)
        XCTAssertEqual(second, "DSC00001_4.JPG")
        let free = DestinationLayout.uniqueFilename(preferred: "DSC00002.JPG", used: used)
        XCTAssertEqual(free, "DSC00002.JPG")
    }

    func testRaceNameSanitizingAndJPEGFilter() {
        let zone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(DestinationLayout.sanitizeRaceName("  ", date: date, timeZone: zone), "2023-11-14")
        XCTAssertEqual(DestinationLayout.sanitizeRaceName("Philadelphia Marathon", date: date, timeZone: zone), "Philadelphia-Marathon")
        XCTAssertTrue(DestinationLayout.isJPEG(filename: "DSC00001.JPG"))
        XCTAssertTrue(DestinationLayout.isJPEG(filename: "a.jpeg"))
        XCTAssertFalse(DestinationLayout.isJPEG(filename: "DSC00001.ARW"))
    }

    func testCSVHasEveryFeatureAndEscapesCommas() {
        XCTAssertTrue(FeatureCSV.header.contains("face_found"))
        XCTAssertTrue(FeatureCSV.header.contains("face_sharpness"))
        XCTAssertTrue(FeatureCSV.header.contains("frontal"))
        XCTAssertTrue(FeatureCSV.header.contains("both_eyes"))
        XCTAssertTrue(FeatureCSV.header.contains("face_size"))
        XCTAssertTrue(FeatureCSV.header.contains("face_exposure"))
        XCTAssertTrue(FeatureCSV.header.contains("edge_cut_or_blocked"))
        XCTAssertTrue(FeatureCSV.header.contains("sharpest_tile"))
        XCTAssertTrue(FeatureCSV.header.contains("background_sharpness"))
        XCTAssertTrue(FeatureCSV.header.contains("subject_background_ratio"))
        XCTAssertTrue(FeatureCSV.header.contains("mean_brightness"))
        XCTAssertTrue(FeatureCSV.header.contains("highlight_clip"))
        XCTAssertTrue(FeatureCSV.header.contains("shadow_clip"))
        XCTAssertTrue(FeatureCSV.header.contains("misfire_empty"))
        XCTAssertEqual(FeatureCSV.header.split(separator: ",").count, 33)

        let decision = CullDecision(
            tier: .reject,
            folder: "Rejects/Blur",
            primaryReason: .blur,
            secondaryReasons: [.exposure],
            closenessToT3: 12,
            exposureDirection: .under,
            grade: 10,
            notes: "no_face"
        )
        let row = FeatureLogRow(
            filename: "DSC,1.JPG",
            key: "k",
            dateTimeOriginal: "",
            fileSize: 3,
            pixelWidth: 6000,
            pixelHeight: 4000,
            features: .unreadable,
            decision: decision,
            dryRun: true,
            processedAt: "2024-01-01T00:00:00Z"
        )
        let line = FeatureCSV.line(row)
        XCTAssertTrue(line.hasPrefix("\"DSC,1.JPG\""))
        XCTAssertTrue(line.contains("Rejects/Blur"))
        XCTAssertTrue(line.contains("focus_miss") == false)
        XCTAssertTrue(line.contains("blur"))
        XCTAssertTrue(line.contains("exposure"))
    }

    func testWaterfallCountsAndSummary() {
        let entries = [
            entry("a", tier: "T1", reason: ""),
            entry("b", tier: "T2", reason: ""),
            entry("c", tier: "T3", reason: ""),
            entry("d", tier: "Reject", reason: "blur"),
            entry("e", tier: "Reject", reason: "exposure", direction: "under"),
            entry("f", tier: "Reject", reason: "exposure", direction: "over"),
            entry("g", tier: "Reject", reason: "near_miss")
        ]
        let counts = WaterfallCounts.tally(entries)
        XCTAssertEqual(counts.input, 7)
        XCTAssertEqual(counts.t1, 1)
        XCTAssertEqual(counts.leftAfterT1, 6)
        XCTAssertEqual(counts.t2, 1)
        XCTAssertEqual(counts.leftAfterT2, 5)
        XCTAssertEqual(counts.t3, 1)
        XCTAssertEqual(counts.leftAfterT3, 4)
        XCTAssertEqual(counts.rejectTotal, 4)
        XCTAssertEqual(counts.t1 + counts.t2 + counts.t3 + counts.rejectTotal, counts.input)
        XCTAssertEqual(counts.exposureUnder, 1)
        XCTAssertEqual(counts.exposureOver, 1)

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let timing = RunTiming(
            raceName: "Philadelphia",
            dryRun: false,
            startedAt: start,
            finishedAt: start.addingTimeInterval(14),
            scored: 7,
            skipped: 2,
            copied: 7,
            renamed: 1,
            copyFailures: 0
        )
        let text = SummaryLog.render(entries: entries, timing: timing)
        XCTAssertTrue(text.contains("7 in"))
        XCTAssertTrue(text.contains("1 T1    6 left"))
        XCTAssertTrue(text.contains("1 T2    5 left"))
        XCTAssertTrue(text.contains("1 T3    4 left"))
        XCTAssertTrue(text.contains("4 rejects"))
        XCTAssertTrue(text.contains("Seconds per photo: 2.00"))
        XCTAssertTrue(text.contains("under: 1"))
        XCTAssertTrue(text.contains("Nothing on the card was deleted"))
        XCTAssertEqual(SummaryLog.formatDuration(65), "1:05")
        XCTAssertEqual(SummaryLog.formatDuration(3661), "1:01:01")
    }

    func testConfigRoundTripAndPartialFile() throws {
        let data = try CullConfig.prettyJSON()
        let loaded = try CullConfig.load(from: data)
        XCTAssertEqual(loaded, .default)

        let partial = Data("{\"t3MinSharpestTile\":250,\"maxConcurrent\":2}".utf8)
        let merged = try CullConfig.load(from: partial)
        XCTAssertEqual(merged.t3MinSharpestTile, 250)
        XCTAssertEqual(merged.maxConcurrent, 2)
        XCTAssertEqual(merged.t1MaxYawDegrees, CullConfig.default.t1MaxYawDegrees)
        XCTAssertEqual(merged.t3MinFaceSharpness, 0.22)
        XCTAssertEqual(merged.t3MinSubjectBackgroundRatio, 1.10)
        let clamped = try CullConfig.load(from: Data("{\"maxConcurrent\":0,\"thumbnailMaxPixel\":10}".utf8))
        XCTAssertEqual(clamped.maxConcurrent, 1)
        XCTAssertEqual(clamped.thumbnailMaxPixel, 256)

        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Config/racecull-config.default.json")
        let committed = try Data(contentsOf: url)
        let committedConfig = try CullConfig.load(from: committed)
        XCTAssertEqual(committedConfig, .default)
        let object = try JSONSerialization.jsonObject(with: committed) as? [String: Any]
        let encoded = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(Set(object?.keys.map { $0 } ?? []), Set(encoded?.keys.map { $0 } ?? []))
    }

    func testTrainingSeparatesKeepersAndIsDeterministic() throws {
        var rows: [TrainingExample] = []
        for index in 0..<40 {
            var keeper = [Double](repeating: 0, count: 14)
            var reject = [Double](repeating: 0, count: 14)
            keeper[0] = 4
            keeper[7] = 3
            reject[0] = -4
            reject[7] = -3
            keeper[3] = Double(index) * 0.0001
            rows.append(TrainingExample(inputs: keeper, isKeeper: true))
            rows.append(TrainingExample(inputs: reject, isKeeper: false))
        }
        let first = try LogisticTrainer.fit(rows, seed: 7)
        let second = try LogisticTrainer.fit(rows, seed: 7)
        XCTAssertEqual(first.holdoutAccuracy, 1, accuracy: 0.0001)
        XCTAssertEqual(first.holdoutAccuracy, second.holdoutAccuracy)
        XCTAssertEqual(first.model.weights, second.model.weights)
        XCTAssertGreaterThan(first.holdoutCount, 0)
        XCTAssertEqual(first.keeperCount, 40)
        XCTAssertEqual(first.rejectCount, 40)

        let modelData = try first.model.prettyJSON()
        let restored = try GradeModel.load(from: modelData)
        XCTAssertEqual(restored.weights, first.model.weights)

        var hero = PhotoFeatures.unreadable
        hero.misfireEmpty = 0
        hero.meanBrightness = 0.46
        hero.shadowClip = 0
        hero.faceFound = true
        hero.sharpestTile = 2500
        let dud = PhotoFeatures.unreadable
        let heroGrade = restored.grade(for: hero, config: .default)
        let dudGrade = restored.grade(for: dud, config: .default)
        XCTAssertGreaterThan(heroGrade, dudGrade)
    }

    func testTrainingRejectsATinySet() {
        let rows = (0..<3).map { _ in
            TrainingExample(inputs: [Double](repeating: 0, count: 14), isKeeper: true)
        }
        XCTAssertThrowsError(try LogisticTrainer.fit(rows)) { error in
            guard case TrainError.notEnoughSamples = error else {
                return XCTFail("unexpected \(error)")
            }
        }
    }

    func testModelInputsAreFourteenAndClamped() {
        let inputs = GradeModel.inputs(features: .unreadable, config: .default)
        XCTAssertEqual(inputs.count, 14)
        XCTAssertEqual(GradeModel.featureNames.count, 14)
        XCTAssertEqual(inputs[0], 0)
        XCTAssertEqual(inputs[13], 0, accuracy: 0.0001)
    }

    private func sampleEntry(key: PhotoKey, dryRun: Bool, tier: String = "Reject") -> ManifestEntry {
        ManifestEntry(
            filename: key.filename,
            dateTimeOriginal: key.dateTimeOriginal,
            fileSize: key.fileSize,
            key: key.value,
            sourceRelativePath: "DCIM/100MSDCF/\(key.filename)",
            tier: tier,
            destinationRelativePath: dryRun ? "" : "T1/\(key.filename)",
            grade: 10,
            primaryReason: tier == "T1" ? "" : "blur",
            secondaryReasons: [],
            closenessToT3: 10,
            exposureDirection: "none",
            dryRun: dryRun,
            processedAt: "2024-01-01T00:00:00Z"
        )
    }

    private func entry(_ name: String, tier: String, reason: String, direction: String = "none") -> ManifestEntry {
        ManifestEntry(
            filename: name,
            dateTimeOriginal: "2024:01:01 00:00:00",
            fileSize: 10,
            key: "\(name)|2024:01:01 00:00:00|10",
            sourceRelativePath: name,
            tier: tier,
            destinationRelativePath: name,
            grade: 1,
            primaryReason: reason,
            secondaryReasons: [],
            closenessToT3: 1,
            exposureDirection: direction,
            dryRun: false,
            processedAt: "2024-01-01T00:00:00Z"
        )
    }

    private func makeTemp(_ name: String) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString + "-" + name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    private func removeTemp(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
