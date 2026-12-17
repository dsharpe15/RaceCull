import XCTest
@testable import RaceCullCore

final class TierAndGradeTests: XCTestCase {
    private let config = CullConfig.default

    func testT1BeatsT2WhenTheFaceIsLooking() {
        let decision = CullPipeline.decide(features: lookingFace(), config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .t1)
        XCTAssertEqual(decision.folder, "T1")
        XCTAssertNil(decision.primaryReason)
        XCTAssertGreaterThanOrEqual(decision.grade, 80)
    }

    func testProfileFaceIsT2() {
        var features = lookingFace()
        features.yawDegrees = 50
        features.frontal = 0.1
        features.bothEyes = true
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .t2)
        XCTAssertEqual(decision.folder, "T2")
    }

    func testSunglassesAreT2() {
        var features = lookingFace()
        features.bothEyes = false
        features.frontal = 0.9
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .t2)
    }

    func testTinyFaceFallsThroughToT3() {
        var features = sharpFrame()
        features.faceFound = true
        features.faceSize = 0.001
        features.faceCount = 2
        features.faceSharpness = 0.8
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .t3)
        XCTAssertEqual(decision.folder, "T3")
    }

    func testEdgeCutFaceFallsThroughToT3() {
        var features = sharpFrame()
        features.faceFound = true
        features.faceSize = 0.04
        features.edgeCut = true
        features.faceSharpness = 0.9
        features.bothEyes = true
        features.yawDegrees = 0
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .t3)
    }

    func testNoFaceButSharpFrameIsT3() {
        let decision = CullPipeline.decide(features: sharpFrame(), config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .t3)
        XCTAssertGreaterThan(decision.grade, 50)
    }

    func testBlurReject() {
        var features = sharpFrame()
        features.sharpestTile = 20
        features.backgroundSharpness = 10
        features.subjectBackgroundRatio = 1
        features.misfireEmpty = 0
        features.luminanceStdDev = 40
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertEqual(decision.primaryReason, .blur)
        XCTAssertEqual(decision.folder, "Rejects/Blur")
        XCTAssertLessThan(decision.grade, 45)
    }

    func testExposureUnderAndOver() {
        var dark = sharpFrame()
        dark.meanBrightness = 0.05
        dark.shadowClip = 0.4
        let under = CullPipeline.decide(features: dark, config: config, model: .builtIn)
        XCTAssertEqual(under.primaryReason, .exposure)
        XCTAssertEqual(under.exposureDirection, .under)
        XCTAssertEqual(under.folder, "Rejects/Exposure")

        var bright = sharpFrame()
        bright.meanBrightness = 0.94
        bright.highlightClip = 0.35
        let over = CullPipeline.decide(features: bright, config: config, model: .builtIn)
        XCTAssertEqual(over.primaryReason, .exposure)
        XCTAssertEqual(over.exposureDirection, .over)
    }

    func testFocusMissWhenBackgroundIsSharper() {
        var features = sharpFrame()
        features.sharpestTile = 1800
        features.backgroundSharpness = 1600
        features.subjectBackgroundRatio = 0.25
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.primaryReason, .focusMiss)
        XCTAssertEqual(decision.folder, "Rejects/FocusMiss")
    }

    func testSoftSubjectWithSoftBackgroundIsBlurNotFocusMiss() {
        var features = sharpFrame()
        features.sharpestTile = 30
        features.backgroundSharpness = 20
        features.subjectBackgroundRatio = 0.2
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.primaryReason, .blur)
    }

    func testEmptyFrame() {
        let decision = CullPipeline.decide(features: .unreadable, config: config, model: .builtIn)
        XCTAssertEqual(decision.primaryReason, .empty)
        XCTAssertEqual(decision.folder, "Rejects/Empty")
        XCTAssertLessThan(decision.grade, 25)
    }

    func testNearMissWhenSharpnessIsJustShort() {
        var features = sharpFrame()
        features.sharpestTile = config.t3MinSharpestTile * 0.9
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertEqual(decision.primaryReason, .nearMiss)
        XCTAssertEqual(decision.folder, "Rejects/NearMiss")
        XCTAssertGreaterThanOrEqual(decision.closenessToT3, config.nearMissMinCloseness)
        XCTAssertLessThan(decision.closenessToT3, 100)
    }

    func testSecondaryReasonsWhenTwoGatesFailHard() {
        var features = sharpFrame()
        features.sharpestTile = 15
        features.meanBrightness = 0.02
        features.shadowClip = 0.5
        features.misfireEmpty = 0
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertFalse(decision.secondaryReasons.isEmpty)
        XCTAssertNotEqual(decision.primaryReason, .nearMiss)
    }

    func testLookingButSoftFaceIsNotT2() {
        var features = lookingFace()
        features.faceSharpness = 0.1
        features.sharpestTile = 30
        features.backgroundSharpness = 15
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertNotEqual(decision.tier, .t2)
    }

    func testGradeOrdersKeeperAboveFrameAboveBlur() {
        let hero = CullPipeline.decide(features: lookingFace(), config: config, model: .builtIn).grade
        let frame = CullPipeline.decide(features: sharpFrame(), config: config, model: .builtIn).grade
        var blurFeatures = sharpFrame()
        blurFeatures.sharpestTile = 20
        blurFeatures.backgroundSharpness = 10
        blurFeatures.subjectBackgroundRatio = 0.4
        blurFeatures.misfireEmpty = 0.1
        let blur = CullPipeline.decide(features: blurFeatures, config: config, model: .builtIn).grade
        let empty = CullPipeline.decide(features: .unreadable, config: config, model: .builtIn).grade
        XCTAssertGreaterThan(hero, frame)
        XCTAssertGreaterThan(frame, blur)
        XCTAssertGreaterThan(blur, empty)
    }

    func testFirstTierWinsAndClosenessStaysInRange() {
        let decision = CullPipeline.decide(features: lookingFace(), config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .t1)
        XCTAssertGreaterThanOrEqual(decision.closenessToT3, 0)
        XCTAssertLessThanOrEqual(decision.closenessToT3, 100)
    }

    private func sharpFrame() -> PhotoFeatures {
        PhotoFeatures(
            faceFound: false,
            faceSharpness: 0,
            frontal: 0,
            bothEyes: false,
            faceSize: 0,
            faceExposure: 0,
            edgeCut: false,
            blocked: false,
            sharpestTile: 1600,
            backgroundSharpness: 280,
            subjectBackgroundRatio: 1.8,
            meanBrightness: 0.46,
            highlightClip: 0.01,
            shadowClip: 0.02,
            misfireEmpty: 0.02,
            luminanceStdDev: 35,
            notes: "no_face"
        )
    }

    private func lookingFace() -> PhotoFeatures {
        var features = sharpFrame()
        features.faceFound = true
        features.faceSharpness = 0.86
        features.frontal = 0.94
        features.bothEyes = true
        features.faceSize = 0.02
        features.faceExposure = 0.95
        features.yawDegrees = 4
        features.rollDegrees = 2
        features.faceCount = 1
        features.sharpestTile = 2200
        features.notes = "looking"
        return features
    }
}
