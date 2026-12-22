import Foundation

public enum Tier: String, Codable, Equatable, Sendable {
    case t1 = "T1"
    /// Wave 2 keepers rescued or cropped after auto-cull. Scoring never produces this.
    case t1Rescue = "T1Rescue"
    case t2 = "T2"
    case t3 = "T3"
    case reject = "Reject"
}

public enum RejectReason: String, Codable, Equatable, CaseIterable, Sendable {
    case blur
    case exposure
    case focusMiss = "focus_miss"
    case empty
    case nearMiss = "near_miss"
    /// A person moved the copy into Rejects from the review screen. Scoring never produces this.
    case manual

    public var folderName: String {
        switch self {
        case .blur: return "Blur"
        case .exposure: return "Exposure"
        case .focusMiss: return "FocusMiss"
        case .empty: return "Empty"
        case .nearMiss: return "NearMiss"
        case .manual: return "Manual"
        }
    }
}

public enum ExposureDirection: String, Codable, Equatable, Sendable {
    case under
    case over
    case both
    case none
}

public struct TierOutcome: Equatable, Sendable {
    public var tier: Tier
    public var primaryReason: RejectReason?
    public var secondaryReasons: [RejectReason]
    public var closenessToT3: Double
    public var exposureDirection: ExposureDirection
    public var notes: String
}

public enum TierClassifier {
    /// First matching tier wins: T1, then T2, then T3, then a reject.
    public static func classify(_ features: PhotoFeatures, config: CullConfig) -> TierOutcome {
        let gates = t3Gates(features, config: config)
        let closeness = (gates.map(\.closeness).min() ?? 0) * 100
        let direction = exposureDirection(features, config: config)
        let usable = features.faceFound && !features.edgeCutOrBlocked && features.faceSize >= config.usableFaceMinArea
        let looking = isLooking(features, config: config)

        if usable && looking
            && features.faceSharpness >= config.t1MinFaceSharpness
            && features.faceSize >= config.t1MinFaceArea
            && features.faceExposure >= config.t1MinFaceExposure {
            return TierOutcome(
                tier: .t1,
                primaryReason: nil,
                secondaryReasons: [],
                closenessToT3: closeness,
                exposureDirection: direction,
                notes: features.notes
            )
        }

        // T2 is any usable face that clears the T2 bar. Looking at the camera is
        // not required: a runner who misses one T1 gate (size, sharpness, or
        // exposure) lands here instead of falling through to Reject.
        if usable
            && features.faceSharpness >= config.t2MinFaceSharpness
            && features.faceSize >= config.t2MinFaceArea
            && features.faceExposure >= config.t2MinFaceExposure {
            return TierOutcome(
                tier: .t2,
                primaryReason: nil,
                secondaryReasons: [],
                closenessToT3: closeness,
                exposureDirection: direction,
                notes: features.notes
            )
        }

        // No visible face or head is never a keeper, and it is not a near-miss.
        if !features.faceFound {
            return TierOutcome(
                tier: .reject,
                primaryReason: .empty,
                secondaryReasons: [],
                closenessToT3: closeness,
                exposureDirection: direction,
                notes: features.notes
            )
        }

        let failed = gates.filter { $0.closeness < 0.999 }
        // T3 needs a visible, uncut, unblocked face. It can be smaller than T2.
        if features.faceFound && !features.edgeCutOrBlocked
            && features.faceSharpness >= config.t3MinFaceSharpness
            && failed.isEmpty {
            return TierOutcome(
                tier: .t3,
                primaryReason: nil,
                secondaryReasons: [],
                closenessToT3: closeness,
                exposureDirection: direction,
                notes: features.notes
            )
        }

        let reason: RejectReason
        let secondaries: [RejectReason]
        if closeness >= config.nearMissMinCloseness {
            reason = .nearMiss
            secondaries = failed.map(\.reason)
        } else {
            let worst = failed.min { lhs, rhs in
                if lhs.closeness == rhs.closeness { return lhs.priority < rhs.priority }
                return lhs.closeness < rhs.closeness
            }
            reason = worst?.reason ?? .blur
            secondaries = failed.map(\.reason).filter { $0 != reason }
        }

        var notes = features.notes
        if usable && looking {
            notes = notes.isEmpty ? "below_t1" : notes + "|below_t1"
        }

        return TierOutcome(
            tier: .reject,
            primaryReason: reason,
            secondaryReasons: secondaries,
            closenessToT3: closeness,
            exposureDirection: direction,
            notes: notes
        )
    }

    private struct Gate {
        var reason: RejectReason
        var closeness: Double
        var priority: Int
    }

    private static func t3Gates(_ features: PhotoFeatures, config: CullConfig) -> [Gate] {
        var sharp = closenessHigh(features.sharpestTile, minimum: config.t3MinSharpestTile)
        // A blurry face against a sharp sign or curb must fail blur even when a tile is sharp.
        if features.faceFound {
            let face = closenessHigh(features.faceSharpness, minimum: config.t3MinFaceSharpness)
            sharp = min(sharp, face)
        }
        let ratio: Double
        if features.backgroundSharpness < config.focusMissMinBackground {
            ratio = 1
        } else {
            ratio = closenessHigh(features.subjectBackgroundRatio, minimum: config.t3MinSubjectBackgroundRatio)
        }
        let brightness = closenessWindow(
            features.meanBrightness,
            low: config.t3MinBrightness,
            high: config.t3MaxBrightness
        )
        let highlight = closenessLow(features.highlightClip, maximum: config.t3MaxHighlightClip)
        let shadow = closenessLow(features.shadowClip, maximum: config.t3MaxShadowClip)
        let exposure = min(brightness, highlight, shadow)
        let empty = closenessLow(features.misfireEmpty, maximum: config.t3MaxMisfire)
        return [
            Gate(reason: .empty, closeness: empty, priority: 0),
            Gate(reason: .exposure, closeness: exposure, priority: 1),
            Gate(reason: .focusMiss, closeness: ratio, priority: 2),
            Gate(reason: .blur, closeness: sharp, priority: 3)
        ]
    }

    private static func isLooking(_ features: PhotoFeatures, config: CullConfig) -> Bool {
        guard let yaw = features.yawDegrees else { return false }
        let roll = abs(features.rollDegrees ?? 0)
        return abs(yaw) <= config.t1MaxYawDegrees
            && roll <= config.t1MaxRollDegrees
            && features.bothEyes
    }

    public static func exposureDirection(_ features: PhotoFeatures, config: CullConfig) -> ExposureDirection {
        let under = features.meanBrightness < config.t3MinBrightness || features.shadowClip > config.t3MaxShadowClip
        let over = features.meanBrightness > config.t3MaxBrightness || features.highlightClip > config.t3MaxHighlightClip
        switch (under, over) {
        case (true, true): return .both
        case (true, false): return .under
        case (false, true): return .over
        case (false, false): return .none
        }
    }

    private static func closenessHigh(_ value: Double, minimum: Double) -> Double {
        guard minimum > 0 else { return 1 }
        return MathSupport.clamp(value / minimum)
    }

    private static func closenessLow(_ value: Double, maximum: Double) -> Double {
        if value <= maximum { return 1 }
        let span = max(maximum, 0.02)
        return MathSupport.clamp(1 - (value - maximum) / span)
    }

    private static func closenessWindow(_ value: Double, low: Double, high: Double) -> Double {
        if value >= low && value <= high { return 1 }
        if value < low {
            return MathSupport.clamp(1 - (low - value) / max(low, 0.05))
        }
        return MathSupport.clamp(1 - (value - high) / max(1 - high, 0.05))
    }
}
