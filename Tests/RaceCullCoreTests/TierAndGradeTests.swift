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

    func testEdgeCutFaceIsNotT3() {
        var features = sharpFrame()
        features.faceFound = true
        features.faceSize = 0.04
        features.edgeCut = true
        features.faceSharpness = 0.9
        features.bothEyes = true
        features.yawDegrees = 0
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertNotEqual(decision.tier, .t3)
        XCTAssertEqual(decision.primaryReason, .nearMiss)
        XCTAssertEqual(decision.folder, "Rejects/NearMiss")
    }

    func testNoFaceButSharpFrameIsEmpty() {
        let decision = CullPipeline.decide(features: sharpFrame(), config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertEqual(decision.primaryReason, .empty)
        XCTAssertEqual(decision.folder, "Rejects/Empty")
        XCTAssertNotEqual(decision.primaryReason, .nearMiss)
    }

    func testBlurReject() {
        var features = distantSharpFace()
        features.sharpestTile = 20
        features.backgroundSharpness = 10
        features.subjectBackgroundRatio = 1
        features.faceSharpness = 0.05
        features.faceExposure = 0.2
        features.misfireEmpty = 0
        features.luminanceStdDev = 40
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertEqual(decision.primaryReason, .blur)
        XCTAssertEqual(decision.folder, "Rejects/Blur")
        XCTAssertLessThan(decision.grade, 45)
    }

    func testExposureUnderAndOver() {
        var dark = distantSharpFace()
        dark.meanBrightness = 0.05
        dark.shadowClip = 0.4
        let under = CullPipeline.decide(features: dark, config: config, model: .builtIn)
        XCTAssertEqual(under.primaryReason, .exposure)
        XCTAssertEqual(under.exposureDirection, .under)
        XCTAssertEqual(under.folder, "Rejects/Exposure")

        var bright = distantSharpFace()
        bright.meanBrightness = 0.94
        bright.highlightClip = 0.35
        let over = CullPipeline.decide(features: bright, config: config, model: .builtIn)
        XCTAssertEqual(over.primaryReason, .exposure)
        XCTAssertEqual(over.exposureDirection, .over)
    }

    func testFocusMissWhenBackgroundIsSharper() {
        var features = distantSharpFace()
        features.sharpestTile = 1800
        features.backgroundSharpness = 1600
        features.subjectBackgroundRatio = 0.25
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.primaryReason, .focusMiss)
        XCTAssertEqual(decision.folder, "Rejects/FocusMiss")
    }

    func testSoftSubjectWithSoftBackgroundIsBlurNotFocusMiss() {
        var features = distantSharpFace()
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
        var features = distantSharpFace()
        features.sharpestTile = config.t3MinSharpestTile * 0.9
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertEqual(decision.primaryReason, .nearMiss)
        XCTAssertEqual(decision.folder, "Rejects/NearMiss")
        XCTAssertGreaterThanOrEqual(decision.closenessToT3, config.nearMissMinCloseness)
        XCTAssertLessThan(decision.closenessToT3, 100)
    }

    func testSecondaryReasonsWhenTwoGatesFailHard() {
        var features = distantSharpFace()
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
        let hero = CullPipeline.decide(features: lookingFace(), config: config, model: .builtIn)
        let frame = CullPipeline.decide(features: distantSharpFace(), config: config, model: .builtIn)
        var blurFeatures = distantSharpFace()
        blurFeatures.sharpestTile = 20
        blurFeatures.backgroundSharpness = 10
        blurFeatures.subjectBackgroundRatio = 0.4
        blurFeatures.faceSharpness = 0.05
        blurFeatures.misfireEmpty = 0.1
        let blur = CullPipeline.decide(features: blurFeatures, config: config, model: .builtIn)
        let empty = CullPipeline.decide(features: .unreadable, config: config, model: .builtIn)
        XCTAssertEqual(hero.tier, .t1)
        XCTAssertEqual(frame.tier, .t3)
        XCTAssertEqual(blur.primaryReason, .blur)
        XCTAssertEqual(empty.primaryReason, .empty)
        XCTAssertGreaterThan(hero.grade, frame.grade)
        XCTAssertGreaterThan(frame.grade, blur.grade)
        XCTAssertGreaterThan(blur.grade, empty.grade)
    }

    func testLookingFaceMissingOneT1GateFallsToT2() {
        var small = lookingFace()
        small.faceSize = 0.008
        let size = CullPipeline.decide(features: small, config: config, model: .builtIn)
        XCTAssertGreaterThanOrEqual(small.faceSize, config.t2MinFaceArea)
        XCTAssertLessThan(small.faceSize, config.t1MinFaceArea)
        XCTAssertEqual(size.tier, .t2, "face size between the T2 and T1 minimums")
        XCTAssertEqual(size.folder, "T2")
        XCTAssertNil(size.primaryReason)
        XCTAssertNotEqual(size.primaryReason, .nearMiss)

        var soft = lookingFace()
        soft.faceSharpness = 0.36
        let sharpness = CullPipeline.decide(features: soft, config: config, model: .builtIn)
        XCTAssertGreaterThanOrEqual(soft.faceSharpness, config.t2MinFaceSharpness)
        XCTAssertLessThan(soft.faceSharpness, config.t1MinFaceSharpness)
        XCTAssertEqual(sharpness.tier, .t2, "face sharpness between the T2 and T1 minimums")
        XCTAssertNil(sharpness.primaryReason)

        var dim = lookingFace()
        dim.faceExposure = 0.55
        let exposure = CullPipeline.decide(features: dim, config: config, model: .builtIn)
        XCTAssertGreaterThanOrEqual(dim.faceExposure, config.t2MinFaceExposure)
        XCTAssertLessThan(dim.faceExposure, config.t1MinFaceExposure)
        XCTAssertEqual(exposure.tier, .t2, "face exposure between the T2 and T1 minimums")
        XCTAssertNil(exposure.primaryReason)
    }

    func testLookingFaceBelowT2StillReachesT3() {
        var features = lookingFace()
        features.faceSharpness = 0.25
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertLessThan(features.faceSharpness, config.t2MinFaceSharpness)
        XCTAssertGreaterThanOrEqual(features.faceSharpness, config.t3MinFaceSharpness)
        XCTAssertEqual(decision.tier, .t3)
        XCTAssertNil(decision.primaryReason)
    }

    func testDistantSharpFaceIsT3() {
        var features = distantSharpFace()
        features.faceSize = config.t2MinFaceArea * 0.5
        features.faceSharpness = config.t3MinFaceSharpness
        features.subjectBackgroundRatio = config.t3MinSubjectBackgroundRatio
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertTrue(features.faceFound)
        XCTAssertFalse(features.edgeCutOrBlocked)
        XCTAssertLessThan(features.faceSize, config.t2MinFaceArea)
        XCTAssertGreaterThanOrEqual(features.faceSharpness, 0.22)
        XCTAssertGreaterThanOrEqual(features.subjectBackgroundRatio, 1.10)
        XCTAssertEqual(decision.tier, .t3)
        XCTAssertEqual(decision.folder, "T3")
        XCTAssertNil(decision.primaryReason)
    }

    func testNoFaceIsEmptyNeverT3OrNearMiss() {
        var features = sharpFrame()
        features.faceFound = false
        features.sharpestTile = 4000
        features.backgroundSharpness = 400
        features.subjectBackgroundRatio = 3
        features.meanBrightness = 0.46
        features.highlightClip = 0
        features.shadowClip = 0
        features.misfireEmpty = 0
        let decision = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(decision.tier, .reject)
        XCTAssertEqual(decision.primaryReason, .empty)
        XCTAssertEqual(decision.folder, "Rejects/Empty")
        XCTAssertNotEqual(decision.tier, .t3)
        XCTAssertNotEqual(decision.primaryReason, .nearMiss)

        features.sharpestTile = config.t3MinSharpestTile * 0.9
        let close = CullPipeline.decide(features: features, config: config, model: .builtIn)
        XCTAssertEqual(close.tier, .reject)
        XCTAssertEqual(close.primaryReason, .empty)
        XCTAssertNotEqual(close.primaryReason, .nearMiss)
    }

    func testBlurryRunnerAgainstSharpBackgroundIsRejected() {
        var ratioMiss = distantSharpFace()
        ratioMiss.sharpestTile = 1800
        ratioMiss.backgroundSharpness = 1600
        ratioMiss.subjectBackgroundRatio = 0.50
        ratioMiss.faceSharpness = 0.50
        let focus = CullPipeline.decide(features: ratioMiss, config: config, model: .builtIn)
        XCTAssertLessThan(ratioMiss.subjectBackgroundRatio, 1.10)
        XCTAssertEqual(focus.tier, .reject)
        XCTAssertEqual(focus.primaryReason, .focusMiss)
        XCTAssertEqual(focus.folder, "Rejects/FocusMiss")
        XCTAssertNotEqual(focus.tier, .t3)

        var faceBlur = distantSharpFace()
        faceBlur.sharpestTile = 2200
        faceBlur.backgroundSharpness = 400
        faceBlur.subjectBackgroundRatio = 2
        faceBlur.faceSharpness = 0.10
        let blur = CullPipeline.decide(features: faceBlur, config: config, model: .builtIn)
        XCTAssertLessThan(faceBlur.faceSharpness, 0.22)
        XCTAssertEqual(blur.tier, .reject)
        XCTAssertEqual(blur.primaryReason, .blur)
        XCTAssertEqual(blur.folder, "Rejects/Blur")
        XCTAssertNotEqual(blur.tier, .t3)

        var oldThreshold = distantSharpFace()
        oldThreshold.subjectBackgroundRatio = 1.0
        oldThreshold.backgroundSharpness = 500
        oldThreshold.sharpestTile = 1600
        oldThreshold.faceSharpness = 0.50
        let raised = CullPipeline.decide(features: oldThreshold, config: config, model: .builtIn)
        XCTAssertEqual(raised.tier, .reject)
        XCTAssertNotEqual(raised.tier, .t3)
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

    /// A visible face too small for T2, sharp enough for T3, with the frame gates passing.
    private func distantSharpFace() -> PhotoFeatures {
        var features = sharpFrame()
        features.faceFound = true
        features.faceSharpness = 0.50
        features.faceSize = 0.002
        features.faceExposure = 0.80
        features.faceCount = 1
        features.edgeCut = false
        features.blocked = false
        features.notes = "tiny_face"
        return features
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
