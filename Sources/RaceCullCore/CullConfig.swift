import Foundation

/// Thresholds Dave can edit without rebuilding. Missing keys keep their defaults.
public struct CullConfig: Codable, Equatable, Sendable {
    public var version: Int
    public var thumbnailMaxPixel: Int
    public var gridColumns: Int
    public var gridRows: Int
    /// Photos in flight. 3 lets the next USB read overlap scoring on the A16.
    public var maxConcurrent: Int
    /// Laplacian variance that maps to a sharpness score of 1.
    public var sharpSaturation: Double
    /// Face area (fraction of the frame) that maps to a size score of 1.
    public var faceSizeSaturation: Double
    /// Subject/background ratio that maps to a ratio score of 1.
    public var ratioSaturation: Double

    public var usableFaceMinArea: Double
    public var edgeMargin: Double
    public var eyeMinAspect: Double

    public var t1MaxYawDegrees: Double
    public var t1MaxRollDegrees: Double
    public var t1MinFaceSharpness: Double
    public var t1MinFaceArea: Double
    public var t1MinFaceExposure: Double

    public var t2MinFaceSharpness: Double
    public var t2MinFaceArea: Double
    public var t2MinFaceExposure: Double

    public var t3MinSharpestTile: Double
    /// Face sharpness (0...1) required for T3. A softer face is blur, even against a sharp background.
    public var t3MinFaceSharpness: Double
    public var t3MinSubjectBackgroundRatio: Double
    public var t3MinBrightness: Double
    public var t3MaxBrightness: Double
    public var t3MaxHighlightClip: Double
    public var t3MaxShadowClip: Double
    public var t3MaxMisfire: Double
    /// Background variance below this is not "sharp background", so a low ratio is blur, not a focus miss.
    public var focusMissMinBackground: Double
    /// A reject whose worst T3 gate is at least this close (0...100) lands in NearMiss.
    public var nearMissMinCloseness: Double

    public var brightnessCenter: Double
    public var brightnessHalfWidth: Double
    public var highlightCutoff: Double
    public var shadowCutoff: Double

    public init(
        version: Int = 1,
        thumbnailMaxPixel: Int = 1800,
        gridColumns: Int = 8,
        gridRows: Int = 6,
        maxConcurrent: Int = 3,
        sharpSaturation: Double = 2500,
        faceSizeSaturation: Double = 0.03,
        ratioSaturation: Double = 2,
        usableFaceMinArea: Double = 0.006,
        edgeMargin: Double = 0.012,
        eyeMinAspect: Double = 0.18,
        t1MaxYawDegrees: Double = 18,
        t1MaxRollDegrees: Double = 28,
        t1MinFaceSharpness: Double = 0.42,
        t1MinFaceArea: Double = 0.010,
        t1MinFaceExposure: Double = 0.70,
        t2MinFaceSharpness: Double = 0.32,
        t2MinFaceArea: Double = 0.006,
        t2MinFaceExposure: Double = 0.45,
        t3MinSharpestTile: Double = 400,
        t3MinFaceSharpness: Double = 0.22,
        t3MinSubjectBackgroundRatio: Double = 1.10,
        t3MinBrightness: Double = 0.16,
        t3MaxBrightness: Double = 0.86,
        t3MaxHighlightClip: Double = 0.10,
        t3MaxShadowClip: Double = 0.15,
        t3MaxMisfire: Double = 0.50,
        focusMissMinBackground: Double = 180,
        nearMissMinCloseness: Double = 70,
        brightnessCenter: Double = 0.46,
        brightnessHalfWidth: Double = 0.42,
        highlightCutoff: Double = 0.98,
        shadowCutoff: Double = 0.02
    ) {
        self.version = version
        self.thumbnailMaxPixel = thumbnailMaxPixel
        self.gridColumns = gridColumns
        self.gridRows = gridRows
        self.maxConcurrent = maxConcurrent
        self.sharpSaturation = sharpSaturation
        self.faceSizeSaturation = faceSizeSaturation
        self.ratioSaturation = ratioSaturation
        self.usableFaceMinArea = usableFaceMinArea
        self.edgeMargin = edgeMargin
        self.eyeMinAspect = eyeMinAspect
        self.t1MaxYawDegrees = t1MaxYawDegrees
        self.t1MaxRollDegrees = t1MaxRollDegrees
        self.t1MinFaceSharpness = t1MinFaceSharpness
        self.t1MinFaceArea = t1MinFaceArea
        self.t1MinFaceExposure = t1MinFaceExposure
        self.t2MinFaceSharpness = t2MinFaceSharpness
        self.t2MinFaceArea = t2MinFaceArea
        self.t2MinFaceExposure = t2MinFaceExposure
        self.t3MinSharpestTile = t3MinSharpestTile
        self.t3MinFaceSharpness = t3MinFaceSharpness
        self.t3MinSubjectBackgroundRatio = t3MinSubjectBackgroundRatio
        self.t3MinBrightness = t3MinBrightness
        self.t3MaxBrightness = t3MaxBrightness
        self.t3MaxHighlightClip = t3MaxHighlightClip
        self.t3MaxShadowClip = t3MaxShadowClip
        self.t3MaxMisfire = t3MaxMisfire
        self.focusMissMinBackground = focusMissMinBackground
        self.nearMissMinCloseness = nearMissMinCloseness
        self.brightnessCenter = brightnessCenter
        self.brightnessHalfWidth = brightnessHalfWidth
        self.highlightCutoff = highlightCutoff
        self.shadowCutoff = shadowCutoff
    }

    public static let `default` = CullConfig()

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = CullConfig.default
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? fallback.version
        thumbnailMaxPixel = try container.decodeIfPresent(Int.self, forKey: .thumbnailMaxPixel) ?? fallback.thumbnailMaxPixel
        gridColumns = try container.decodeIfPresent(Int.self, forKey: .gridColumns) ?? fallback.gridColumns
        gridRows = try container.decodeIfPresent(Int.self, forKey: .gridRows) ?? fallback.gridRows
        maxConcurrent = try container.decodeIfPresent(Int.self, forKey: .maxConcurrent) ?? fallback.maxConcurrent
        sharpSaturation = try container.decodeIfPresent(Double.self, forKey: .sharpSaturation) ?? fallback.sharpSaturation
        faceSizeSaturation = try container.decodeIfPresent(Double.self, forKey: .faceSizeSaturation) ?? fallback.faceSizeSaturation
        ratioSaturation = try container.decodeIfPresent(Double.self, forKey: .ratioSaturation) ?? fallback.ratioSaturation
        usableFaceMinArea = try container.decodeIfPresent(Double.self, forKey: .usableFaceMinArea) ?? fallback.usableFaceMinArea
        edgeMargin = try container.decodeIfPresent(Double.self, forKey: .edgeMargin) ?? fallback.edgeMargin
        eyeMinAspect = try container.decodeIfPresent(Double.self, forKey: .eyeMinAspect) ?? fallback.eyeMinAspect
        t1MaxYawDegrees = try container.decodeIfPresent(Double.self, forKey: .t1MaxYawDegrees) ?? fallback.t1MaxYawDegrees
        t1MaxRollDegrees = try container.decodeIfPresent(Double.self, forKey: .t1MaxRollDegrees) ?? fallback.t1MaxRollDegrees
        t1MinFaceSharpness = try container.decodeIfPresent(Double.self, forKey: .t1MinFaceSharpness) ?? fallback.t1MinFaceSharpness
        t1MinFaceArea = try container.decodeIfPresent(Double.self, forKey: .t1MinFaceArea) ?? fallback.t1MinFaceArea
        t1MinFaceExposure = try container.decodeIfPresent(Double.self, forKey: .t1MinFaceExposure) ?? fallback.t1MinFaceExposure
        t2MinFaceSharpness = try container.decodeIfPresent(Double.self, forKey: .t2MinFaceSharpness) ?? fallback.t2MinFaceSharpness
        t2MinFaceArea = try container.decodeIfPresent(Double.self, forKey: .t2MinFaceArea) ?? fallback.t2MinFaceArea
        t2MinFaceExposure = try container.decodeIfPresent(Double.self, forKey: .t2MinFaceExposure) ?? fallback.t2MinFaceExposure
        t3MinSharpestTile = try container.decodeIfPresent(Double.self, forKey: .t3MinSharpestTile) ?? fallback.t3MinSharpestTile
        t3MinFaceSharpness = try container.decodeIfPresent(Double.self, forKey: .t3MinFaceSharpness) ?? fallback.t3MinFaceSharpness
        t3MinSubjectBackgroundRatio = try container.decodeIfPresent(Double.self, forKey: .t3MinSubjectBackgroundRatio) ?? fallback.t3MinSubjectBackgroundRatio
        t3MinBrightness = try container.decodeIfPresent(Double.self, forKey: .t3MinBrightness) ?? fallback.t3MinBrightness
        t3MaxBrightness = try container.decodeIfPresent(Double.self, forKey: .t3MaxBrightness) ?? fallback.t3MaxBrightness
        t3MaxHighlightClip = try container.decodeIfPresent(Double.self, forKey: .t3MaxHighlightClip) ?? fallback.t3MaxHighlightClip
        t3MaxShadowClip = try container.decodeIfPresent(Double.self, forKey: .t3MaxShadowClip) ?? fallback.t3MaxShadowClip
        t3MaxMisfire = try container.decodeIfPresent(Double.self, forKey: .t3MaxMisfire) ?? fallback.t3MaxMisfire
        focusMissMinBackground = try container.decodeIfPresent(Double.self, forKey: .focusMissMinBackground) ?? fallback.focusMissMinBackground
        nearMissMinCloseness = try container.decodeIfPresent(Double.self, forKey: .nearMissMinCloseness) ?? fallback.nearMissMinCloseness
        brightnessCenter = try container.decodeIfPresent(Double.self, forKey: .brightnessCenter) ?? fallback.brightnessCenter
        brightnessHalfWidth = try container.decodeIfPresent(Double.self, forKey: .brightnessHalfWidth) ?? fallback.brightnessHalfWidth
        highlightCutoff = try container.decodeIfPresent(Double.self, forKey: .highlightCutoff) ?? fallback.highlightCutoff
        shadowCutoff = try container.decodeIfPresent(Double.self, forKey: .shadowCutoff) ?? fallback.shadowCutoff
        sanitize()
    }

    public static func load(from data: Data) throws -> CullConfig {
        try JSONDecoder().decode(CullConfig.self, from: data)
    }

    public static func prettyJSON(_ config: CullConfig = .default) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(config)
    }

    /// Keeps saturation and grid values from dividing by zero or going negative.
    mutating func sanitize() {
        thumbnailMaxPixel = min(4000, max(256, thumbnailMaxPixel))
        gridColumns = min(32, max(1, gridColumns))
        gridRows = min(32, max(1, gridRows))
        maxConcurrent = max(1, maxConcurrent)
        sharpSaturation = max(1, sharpSaturation)
        faceSizeSaturation = max(0.001, faceSizeSaturation)
        ratioSaturation = max(0.1, ratioSaturation)
        usableFaceMinArea = max(0, usableFaceMinArea)
        nearMissMinCloseness = MathSupport.clamp(nearMissMinCloseness, 0, 100)
        brightnessHalfWidth = max(0.05, brightnessHalfWidth)
        highlightCutoff = MathSupport.clamp(highlightCutoff, 0.5, 1)
        shadowCutoff = MathSupport.clamp(shadowCutoff, 0, 0.5)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(thumbnailMaxPixel, forKey: .thumbnailMaxPixel)
        try container.encode(gridColumns, forKey: .gridColumns)
        try container.encode(gridRows, forKey: .gridRows)
        try container.encode(maxConcurrent, forKey: .maxConcurrent)
        try container.encode(sharpSaturation, forKey: .sharpSaturation)
        try container.encode(faceSizeSaturation, forKey: .faceSizeSaturation)
        try container.encode(ratioSaturation, forKey: .ratioSaturation)
        try container.encode(usableFaceMinArea, forKey: .usableFaceMinArea)
        try container.encode(edgeMargin, forKey: .edgeMargin)
        try container.encode(eyeMinAspect, forKey: .eyeMinAspect)
        try container.encode(t1MaxYawDegrees, forKey: .t1MaxYawDegrees)
        try container.encode(t1MaxRollDegrees, forKey: .t1MaxRollDegrees)
        try container.encode(t1MinFaceSharpness, forKey: .t1MinFaceSharpness)
        try container.encode(t1MinFaceArea, forKey: .t1MinFaceArea)
        try container.encode(t1MinFaceExposure, forKey: .t1MinFaceExposure)
        try container.encode(t2MinFaceSharpness, forKey: .t2MinFaceSharpness)
        try container.encode(t2MinFaceArea, forKey: .t2MinFaceArea)
        try container.encode(t2MinFaceExposure, forKey: .t2MinFaceExposure)
        try container.encode(t3MinSharpestTile, forKey: .t3MinSharpestTile)
        try container.encode(t3MinFaceSharpness, forKey: .t3MinFaceSharpness)
        try container.encode(t3MinSubjectBackgroundRatio, forKey: .t3MinSubjectBackgroundRatio)
        try container.encode(t3MinBrightness, forKey: .t3MinBrightness)
        try container.encode(t3MaxBrightness, forKey: .t3MaxBrightness)
        try container.encode(t3MaxHighlightClip, forKey: .t3MaxHighlightClip)
        try container.encode(t3MaxShadowClip, forKey: .t3MaxShadowClip)
        try container.encode(t3MaxMisfire, forKey: .t3MaxMisfire)
        try container.encode(focusMissMinBackground, forKey: .focusMissMinBackground)
        try container.encode(nearMissMinCloseness, forKey: .nearMissMinCloseness)
        try container.encode(brightnessCenter, forKey: .brightnessCenter)
        try container.encode(brightnessHalfWidth, forKey: .brightnessHalfWidth)
        try container.encode(highlightCutoff, forKey: .highlightCutoff)
        try container.encode(shadowCutoff, forKey: .shadowCutoff)
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case thumbnailMaxPixel
        case gridColumns
        case gridRows
        case maxConcurrent
        case sharpSaturation
        case faceSizeSaturation
        case ratioSaturation
        case usableFaceMinArea
        case edgeMargin
        case eyeMinAspect
        case t1MaxYawDegrees
        case t1MaxRollDegrees
        case t1MinFaceSharpness
        case t1MinFaceArea
        case t1MinFaceExposure
        case t2MinFaceSharpness
        case t2MinFaceArea
        case t2MinFaceExposure
        case t3MinSharpestTile
        case t3MinFaceSharpness
        case t3MinSubjectBackgroundRatio
        case t3MinBrightness
        case t3MaxBrightness
        case t3MaxHighlightClip
        case t3MaxShadowClip
        case t3MaxMisfire
        case focusMissMinBackground
        case nearMissMinCloseness
        case brightnessCenter
        case brightnessHalfWidth
        case highlightCutoff
        case shadowCutoff
    }
}
