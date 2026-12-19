import XCTest
@testable import RaceCullCore

final class AnalyzerTests: XCTestCase {
    func testFlatFrameIsEmpty() {
        let image = GrayImage.filled(width: 64, height: 48, value: 128)
        let features = PhotoAnalyzer.analyze(image: image, faces: [], config: .default)
        XCTAssertFalse(features.faceFound)
        XCTAssertLessThan(features.sharpestTile, 5)
        XCTAssertGreaterThan(features.misfireEmpty, 0.9)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(decision.primaryReason, .empty)
    }

    func testSmoothRampIsBlurRatherThanEmpty() {
        let width = 96
        let height = 64
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                pixels[y * width + x] = UInt8(40 + (140 * x / (width - 1)))
            }
        }
        let face = FaceObservation(
            boundingBox: NormRect(x: 0.35, y: 0.30, width: 0.20, height: 0.30),
            captureQuality: 0.05
        )
        let features = PhotoAnalyzer.analyze(
            image: GrayImage(width: width, height: height, pixels: pixels),
            faces: [face],
            config: .default
        )
        XCTAssertLessThan(features.misfireEmpty, 0.5)
        XCTAssertLessThan(features.sharpestTile, 30)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(decision.primaryReason, .blur)
    }

    func testCheckerboardWithNoFaceIsEmpty() {
        let image = checkerboard(width: 96, height: 72, cell: 3)
        let features = PhotoAnalyzer.analyze(image: image, faces: [], config: .default)
        XCTAssertFalse(features.faceFound)
        XCTAssertGreaterThan(features.sharpestTile, CullConfig.default.t3MinSharpestTile)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertEqual(decision.primaryReason, .empty, "sharpest \(features.sharpestTile) ratio \(features.subjectBackgroundRatio) brightness \(features.meanBrightness) clip \(features.highlightClip)/\(features.shadowClip) misfire \(features.misfireEmpty)")
        XCTAssertNotEqual(decision.tier, .t3)
        XCTAssertNotEqual(decision.primaryReason, .nearMiss)
    }

    func testSharpBorderAndFlatCenterIsFocusMiss() {
        let image = sharpBorderFlatCenter()
        let face = FaceObservation(
            boundingBox: NormRect(x: 0.42, y: 0.40, width: 0.08, height: 0.10),
            captureQuality: 0.60
        )
        let features = PhotoAnalyzer.analyze(image: image, faces: [face], config: .default)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(
            decision.primaryReason,
            .focusMiss,
            "sharpest \(features.sharpestTile) bg \(features.backgroundSharpness) ratio \(features.subjectBackgroundRatio) misfire \(features.misfireEmpty) brightness \(features.meanBrightness)"
        )
    }

    func testOpenFrontalFaceOnASharpFrameIsT1() async throws {
        let image = checkerboard(width: 96, height: 72, cell: 3)
        let face = FaceObservation(
            boundingBox: NormRect(x: 0.30, y: 0.28, width: 0.36, height: 0.40),
            yawRadians: 0.05,
            rollRadians: 0.02,
            captureQuality: 0.88,
            landmarks: openFace()
        )
        let features = try await PhotoAnalyzer.analyze(
            image: image,
            detector: FixedFaceDetector(faces: [face]),
            config: .default
        )
        XCTAssertTrue(features.faceFound)
        XCTAssertTrue(features.bothEyes)
        XCTAssertGreaterThan(features.frontal, 0.8)
        XCTAssertFalse(features.edgeCutOrBlocked)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(decision.tier, .t1, features.notes)
    }

    func testBestQualifyingFaceIsTheOneThatIsScored() {
        let image = checkerboard(width: 96, height: 72, cell: 3)
        let largeTurnedAway = FaceObservation(
            boundingBox: NormRect(x: 0.12, y: 0.22, width: 0.34, height: 0.42),
            yawRadians: 1.15,
            rollRadians: 0.02,
            captureQuality: 0.55,
            landmarks: openFace()
        )
        let smallerLooking = FaceObservation(
            boundingBox: NormRect(x: 0.58, y: 0.30, width: 0.16, height: 0.20),
            yawRadians: 0.04,
            rollRadians: 0.02,
            captureQuality: 0.90,
            landmarks: openFace()
        )
        let features = PhotoAnalyzer.analyze(
            image: image,
            faces: [largeTurnedAway, smallerLooking],
            config: .default
        )
        XCTAssertEqual(features.faceCount, 2)
        XCTAssertEqual(features.faceSize, smallerLooking.boundingBox.area, accuracy: 0.0001)
        XCTAssertEqual(features.faceSharpness, 0.90, accuracy: 0.0001)
        XCTAssertTrue(features.notes.contains("best_face"))
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(decision.tier, .t1, features.notes)
    }

    func testLargeTurnedAwayFaceAndSmallerCameraFacingFaceIsT1() {
        let image = checkerboard(width: 96, height: 72, cell: 3)
        let largeSoft = FaceObservation(
            boundingBox: NormRect(x: 0.10, y: 0.18, width: 0.36, height: 0.46),
            yawRadians: 1.20,
            rollRadians: 0.04,
            captureQuality: 0.18,
            landmarks: openFace()
        )
        let smallerSharp = FaceObservation(
            boundingBox: NormRect(x: 0.56, y: 0.28, width: 0.18, height: 0.22),
            yawRadians: 0.03,
            rollRadians: 0.01,
            captureQuality: 0.88,
            landmarks: openFace()
        )
        let features = PhotoAnalyzer.analyze(image: image, faces: [largeSoft, smallerSharp], config: .default)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(features.faceCount, 2)
        XCTAssertEqual(decision.tier, .t1, "sharpness \(features.faceSharpness) size \(features.faceSize) yaw \(features.yawDegrees ?? -1) notes \(features.notes)")
    }

    func testLargeBlurryFaceAndSharpSideGlancingFaceIsT2() {
        let image = checkerboard(width: 96, height: 72, cell: 3)
        let largeBlurry = FaceObservation(
            boundingBox: NormRect(x: 0.10, y: 0.18, width: 0.36, height: 0.46),
            yawRadians: 0.04,
            rollRadians: 0.02,
            captureQuality: 0.08,
            landmarks: openFace()
        )
        let smallerGlance = FaceObservation(
            boundingBox: NormRect(x: 0.56, y: 0.28, width: 0.18, height: 0.22),
            yawRadians: 0.90,
            rollRadians: 0.02,
            captureQuality: 0.72,
            landmarks: openFace()
        )
        let features = PhotoAnalyzer.analyze(image: image, faces: [largeBlurry, smallerGlance], config: .default)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(features.faceCount, 2)
        XCTAssertEqual(decision.tier, .t2, "sharpness \(features.faceSharpness) size \(features.faceSize) yaw \(features.yawDegrees ?? -1) notes \(features.notes)")
        XCTAssertGreaterThan(abs(features.yawDegrees ?? 0), CullConfig.default.t1MaxYawDegrees)
    }

    func testMultipleUnusableFacesAreRejected() {
        let image = checkerboard(width: 96, height: 72, cell: 3)
        let blockedLarge = FaceObservation(
            boundingBox: NormRect(x: 0.12, y: 0.20, width: 0.32, height: 0.40),
            yawRadians: 0.02,
            rollRadians: 0.01,
            captureQuality: 0.91
        )
        let blockedSmall = FaceObservation(
            boundingBox: NormRect(x: 0.58, y: 0.30, width: 0.16, height: 0.20),
            yawRadians: 0.03,
            rollRadians: 0.01,
            captureQuality: 0.86
        )
        let features = PhotoAnalyzer.analyze(image: image, faces: [blockedLarge, blockedSmall], config: .default)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(features.faceCount, 2)
        XCTAssertTrue(features.faceFound)
        XCTAssertTrue(features.edgeCutOrBlocked)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertNotEqual(decision.tier, .t1)
        XCTAssertNotEqual(decision.tier, .t2)
        XCTAssertNotEqual(decision.tier, .t3)
    }

    func testNoFaceStaysRejectedWhenTheFrameIsSharp() {
        let image = checkerboard(width: 96, height: 72, cell: 3)
        let features = PhotoAnalyzer.analyze(image: image, faces: [], config: .default)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertFalse(features.faceFound)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertEqual(decision.primaryReason, .empty)
    }

    func testTinyFaceMeasuresSubjectOnTheRunner() {
        let image = sharpFrameWithFlatCorner()
        let box = NormRect(x: 0.05, y: 0.05, width: 0.04, height: 0.04)
        let face = FaceObservation(boundingBox: box, captureQuality: 0.40)
        let config = CullConfig.default
        let features = PhotoAnalyzer.analyze(image: image, faces: [face], config: config)
        XCTAssertTrue(features.faceFound)
        XCTAssertLessThan(features.faceSize, config.usableFaceMinArea)
        XCTAssertFalse(features.edgeCut)
        XCTAssertTrue(features.notes.contains("tiny_face"))

        let onRunner = Sharpness.measure(
            image: image,
            columns: config.gridColumns,
            rows: config.gridRows,
            subject: .rectangle(box.expanded(by: 1.7).clampedToUnitSquare())
        )
        let central = Sharpness.measure(
            image: image,
            columns: config.gridColumns,
            rows: config.gridRows,
            subject: .centralBand
        )
        XCTAssertEqual(features.subjectBackgroundRatio, onRunner.ratio, accuracy: 0.0001)
        XCTAssertLessThan(features.subjectBackgroundRatio, 1.10)
        XCTAssertGreaterThan(central.ratio, features.subjectBackgroundRatio)
        XCTAssertGreaterThan(central.ratio, 1.10)
    }

    func testEdgeCutFaceStillUsesTheCentralBand() {
        let image = sharpFrameWithFlatCorner()
        let box = NormRect(x: 0.0, y: 0.05, width: 0.04, height: 0.04)
        let face = FaceObservation(boundingBox: box, captureQuality: 0.40)
        let config = CullConfig.default
        let features = PhotoAnalyzer.analyze(image: image, faces: [face], config: config)
        XCTAssertTrue(features.edgeCut)
        let central = Sharpness.measure(
            image: image,
            columns: config.gridColumns,
            rows: config.gridRows,
            subject: .centralBand
        )
        XCTAssertEqual(features.subjectBackgroundRatio, central.ratio, accuracy: 0.0001)
    }

    func testEdgeTouchingBoxIsFlagged() {
        let rect = NormRect(x: 0.0, y: 0.2, width: 0.3, height: 0.3)
        XCTAssertTrue(PhotoAnalyzer.isEdgeCut(rect, margin: 0.012))
        let inside = NormRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3)
        XCTAssertFalse(PhotoAnalyzer.isEdgeCut(inside, margin: 0.012))
    }

    private func checkerboard(width: Int, height: Int, cell: Int) -> GrayImage {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let on = ((x / cell) + (y / cell)) % 2 == 0
                pixels[y * width + x] = on ? 200 : 40
            }
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    /// Sharp central band, softer outer tiles, and a flat tile (0, 0) where a distant runner sits.
    private func sharpFrameWithFlatCorner() -> GrayImage {
        let width = 80
        let height = 60
        let columns = 8
        let rows = 6
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let tx = min(columns - 1, x * columns / width)
                let ty = min(rows - 1, y * rows / height)
                if tx == 0 && ty == 0 {
                    pixels[y * width + x] = 140
                } else if tx >= 2 && tx < 6 && ty >= 1 && ty < 5 {
                    let on = ((x / 2) + (y / 2)) % 2 == 0
                    pixels[y * width + x] = on ? 220 : 20
                } else {
                    pixels[y * width + x] = UInt8(80 + (x % 20))
                }
            }
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    private func sharpBorderFlatCenter() -> GrayImage {
        let width = 80
        let height = 60
        let columns = 8
        let rows = 6
        var pixels = [UInt8](repeating: 140, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let tx = min(columns - 1, x * columns / width)
                let ty = min(rows - 1, y * rows / height)
                let subject = tx >= 2 && tx < 6 && ty >= 1 && ty < 5
                if !subject {
                    let on = ((x / 3) + (y / 3)) % 2 == 0
                    pixels[y * width + x] = on ? 200 : 40
                }
            }
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    private func openFace() -> FaceLandmarks {
        let eye = [
            NormPoint(x: 0.15, y: 0.50),
            NormPoint(x: 0.50, y: 0.85),
            NormPoint(x: 0.85, y: 0.50),
            NormPoint(x: 0.50, y: 0.15)
        ]
        return FaceLandmarks(
            leftEye: eye,
            rightEye: eye,
            nose: [NormPoint(x: 0.5, y: 0.4), NormPoint(x: 0.5, y: 0.2)],
            outerLips: [NormPoint(x: 0.3, y: 0.15), NormPoint(x: 0.7, y: 0.15), NormPoint(x: 0.5, y: 0.05)]
        )
    }
}
