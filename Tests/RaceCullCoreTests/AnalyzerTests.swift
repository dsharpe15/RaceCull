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
        let features = PhotoAnalyzer.analyze(
            image: GrayImage(width: width, height: height, pixels: pixels),
            faces: [],
            config: .default
        )
        XCTAssertLessThan(features.misfireEmpty, 0.5)
        XCTAssertLessThan(features.sharpestTile, 30)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(decision.primaryReason, .blur)
    }

    func testCheckerboardWithNoFaceIsT3() {
        let image = checkerboard(width: 96, height: 72, cell: 3)
        let features = PhotoAnalyzer.analyze(image: image, faces: [], config: .default)
        XCTAssertGreaterThan(features.sharpestTile, CullConfig.default.t3MinSharpestTile)
        let decision = CullPipeline.decide(features: features, config: .default, model: .builtIn)
        XCTAssertEqual(decision.tier, .t3, "sharpest \(features.sharpestTile) ratio \(features.subjectBackgroundRatio) brightness \(features.meanBrightness) clip \(features.highlightClip)/\(features.shadowClip) misfire \(features.misfireEmpty)")
    }

    func testSharpBorderAndFlatCenterIsFocusMiss() {
        let image = sharpBorderFlatCenter()
        let features = PhotoAnalyzer.analyze(image: image, faces: [], config: .default)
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

    func testLargestFaceIsTheOneThatIsScored() {
        let image = GrayImage.filled(width: 40, height: 40, value: 100)
        let tiny = FaceObservation(boundingBox: NormRect(x: 0.1, y: 0.1, width: 0.05, height: 0.05))
        let large = FaceObservation(
            boundingBox: NormRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4),
            yawRadians: 0,
            rollRadians: 0,
            captureQuality: 0.5,
            landmarks: openFace()
        )
        let features = PhotoAnalyzer.analyze(image: image, faces: [tiny, large], config: .default)
        XCTAssertEqual(features.faceCount, 2)
        XCTAssertEqual(features.faceSize, 0.16, accuracy: 0.0001)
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
