import Foundation

/// Logistic grade. Built-in weights are hand-set. Training replaces them.
public struct GradeModel: Codable, Equatable, Sendable {
    public static let featureNames: [String] = [
        "face_found",
        "face_sharpness",
        "frontal",
        "both_eyes",
        "face_size",
        "face_exposure",
        "not_edge_cut",
        "sharpest_tile",
        "background_sharpness",
        "subject_background_ratio",
        "brightness_goodness",
        "highlight_headroom",
        "shadow_headroom",
        "not_empty"
    ]

    public var featureNames: [String]
    public var weights: [Double]
    public var bias: Double
    /// Training standardization. The built-in model uses mean 0 and std 1.
    public var mean: [Double]
    public var std: [Double]
    public var holdoutAccuracy: Double?
    public var trainedAt: String?
    public var trainCount: Int?
    public var holdoutCount: Int?
    public var keeperCount: Int?
    public var rejectCount: Int?

    public init(
        featureNames: [String],
        weights: [Double],
        bias: Double,
        mean: [Double],
        std: [Double],
        holdoutAccuracy: Double? = nil,
        trainedAt: String? = nil,
        trainCount: Int? = nil,
        holdoutCount: Int? = nil,
        keeperCount: Int? = nil,
        rejectCount: Int? = nil
    ) {
        self.featureNames = featureNames
        self.weights = weights
        self.bias = bias
        self.mean = mean
        self.std = std
        self.holdoutAccuracy = holdoutAccuracy
        self.trainedAt = trainedAt
        self.trainCount = trainCount
        self.holdoutCount = holdoutCount
        self.keeperCount = keeperCount
        self.rejectCount = rejectCount
    }

    public static let builtIn = GradeModel(
        featureNames: GradeModel.featureNames,
        weights: [
            0.30, 0.60, 0.40, 0.30, 0.20, 0.25, 0.10,
            2.00, -0.20, 0.80, 0.35, 0.15, 0.15, 0.80
        ],
        bias: -2.6,
        mean: [Double](repeating: 0, count: GradeModel.featureNames.count),
        std: [Double](repeating: 1, count: GradeModel.featureNames.count)
    )

    public var isTrained: Bool { trainedAt != nil }

    /// Model inputs derived from the 14 logged features. Higher is better except background sharpness.
    public static func inputs(features: PhotoFeatures, config: CullConfig) -> [Double] {
        let sharpScale = max(config.sharpSaturation, 1)
        let size = MathSupport.clamp(features.faceSize / max(config.faceSizeSaturation, 0.001))
        let sharpest = MathSupport.clamp(features.sharpestTile / sharpScale)
        let background = MathSupport.clamp(features.backgroundSharpness / sharpScale)
        let ratio = MathSupport.clamp(features.subjectBackgroundRatio / max(config.ratioSaturation, 0.1))
        let brightness = brightnessGoodness(
            features.meanBrightness,
            center: config.brightnessCenter,
            halfWidth: config.brightnessHalfWidth
        )
        return [
            features.faceFound ? 1 : 0,
            MathSupport.clamp(features.faceSharpness),
            MathSupport.clamp(features.frontal),
            features.bothEyes ? 1 : 0,
            size,
            MathSupport.clamp(features.faceExposure),
            features.edgeCutOrBlocked ? 0 : 1,
            sharpest,
            background,
            ratio,
            brightness,
            MathSupport.clamp(1 - features.highlightClip),
            MathSupport.clamp(1 - features.shadowClip),
            MathSupport.clamp(1 - features.misfireEmpty)
        ]
    }

    public func grade(for features: PhotoFeatures, config: CullConfig) -> Double {
        let raw = GradeModel.inputs(features: features, config: config)
        let width = min(raw.count, weights.count, mean.count, std.count)
        guard width > 0 else { return 0 }
        var z = bias
        for index in 0..<width {
            let scale = std[index] > 1e-8 ? std[index] : 1
            let x = (raw[index] - mean[index]) / scale
            z += weights[index] * x
        }
        return MathSupport.clamp(100 * MathSupport.sigmoid(z), 0, 100)
    }

    public static func brightnessGoodness(_ mean: Double, center: Double, halfWidth: Double) -> Double {
        let width = max(halfWidth, 0.05)
        return MathSupport.clamp(1 - abs(mean - center) / width)
    }

    public static func load(from data: Data) throws -> GradeModel {
        let model = try JSONDecoder().decode(GradeModel.self, from: data)
        guard model.weights.count == GradeModel.featureNames.count,
              model.mean.count == model.weights.count,
              model.std.count == model.weights.count else {
            throw GradeModelError.wrongWidth
        }
        return model
    }

    public func prettyJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

public enum GradeModelError: Error, Equatable {
    case wrongWidth
}
