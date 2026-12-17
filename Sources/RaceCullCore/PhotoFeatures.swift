import Foundation

/// The 14 logged features, plus the extra measurements the tier rules need.
public struct PhotoFeatures: Equatable, Sendable {
    public var faceFound: Bool
    public var faceSharpness: Double
    public var frontal: Double
    public var bothEyes: Bool
    public var faceSize: Double
    public var faceExposure: Double
    public var edgeCut: Bool
    public var blocked: Bool

    public var sharpestTile: Double
    public var backgroundSharpness: Double
    public var subjectBackgroundRatio: Double

    public var meanBrightness: Double
    public var highlightClip: Double
    public var shadowClip: Double
    public var misfireEmpty: Double

    public var yawDegrees: Double?
    public var rollDegrees: Double?
    public var faceCount: Int
    public var luminanceStdDev: Double
    public var notes: String

    public var edgeCutOrBlocked: Bool { edgeCut || blocked }

    public init(
        faceFound: Bool,
        faceSharpness: Double,
        frontal: Double,
        bothEyes: Bool,
        faceSize: Double,
        faceExposure: Double,
        edgeCut: Bool,
        blocked: Bool,
        sharpestTile: Double,
        backgroundSharpness: Double,
        subjectBackgroundRatio: Double,
        meanBrightness: Double,
        highlightClip: Double,
        shadowClip: Double,
        misfireEmpty: Double,
        yawDegrees: Double? = nil,
        rollDegrees: Double? = nil,
        faceCount: Int = 0,
        luminanceStdDev: Double = 0,
        notes: String = ""
    ) {
        self.faceFound = faceFound
        self.faceSharpness = faceSharpness
        self.frontal = frontal
        self.bothEyes = bothEyes
        self.faceSize = faceSize
        self.faceExposure = faceExposure
        self.edgeCut = edgeCut
        self.blocked = blocked
        self.sharpestTile = sharpestTile
        self.backgroundSharpness = backgroundSharpness
        self.subjectBackgroundRatio = subjectBackgroundRatio
        self.meanBrightness = meanBrightness
        self.highlightClip = highlightClip
        self.shadowClip = shadowClip
        self.misfireEmpty = misfireEmpty
        self.yawDegrees = yawDegrees
        self.rollDegrees = rollDegrees
        self.faceCount = faceCount
        self.luminanceStdDev = luminanceStdDev
        self.notes = notes
    }

    public static let unreadable = PhotoFeatures(
        faceFound: false,
        faceSharpness: 0,
        frontal: 0,
        bothEyes: false,
        faceSize: 0,
        faceExposure: 0,
        edgeCut: false,
        blocked: false,
        sharpestTile: 0,
        backgroundSharpness: 0,
        subjectBackgroundRatio: 1,
        meanBrightness: 0,
        highlightClip: 0,
        shadowClip: 1,
        misfireEmpty: 1,
        notes: "unreadable"
    )
}
