import Foundation

public struct FaceLandmarks: Equatable, Sendable {
    public var leftEye: [NormPoint]
    public var rightEye: [NormPoint]
    public var leftPupil: NormPoint?
    public var rightPupil: NormPoint?
    public var nose: [NormPoint]
    public var outerLips: [NormPoint]
    public var faceContour: [NormPoint]

    public init(
        leftEye: [NormPoint] = [],
        rightEye: [NormPoint] = [],
        leftPupil: NormPoint? = nil,
        rightPupil: NormPoint? = nil,
        nose: [NormPoint] = [],
        outerLips: [NormPoint] = [],
        faceContour: [NormPoint] = []
    ) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.leftPupil = leftPupil
        self.rightPupil = rightPupil
        self.nose = nose
        self.outerLips = outerLips
        self.faceContour = faceContour
    }
}

/// One face, in the shape Apple Vision reports. The app's Vision adapter fills this.
public struct FaceObservation: Equatable, Sendable {
    public var boundingBox: NormRect
    /// Radians. Zero is facing the camera. Nil when Vision did not report it.
    public var yawRadians: Double?
    /// Radians, in-plane tilt. Nil when Vision did not report it.
    public var rollRadians: Double?
    /// Vision face-capture quality, 0...1, when the quality request returned one.
    public var captureQuality: Double?
    public var landmarks: FaceLandmarks?

    public init(
        boundingBox: NormRect,
        yawRadians: Double? = nil,
        rollRadians: Double? = nil,
        captureQuality: Double? = nil,
        landmarks: FaceLandmarks? = nil
    ) {
        self.boundingBox = boundingBox
        self.yawRadians = yawRadians
        self.rollRadians = rollRadians
        self.captureQuality = captureQuality
        self.landmarks = landmarks
    }
}

/// Face detection sits behind this protocol so tests can supply faces without Vision.
public protocol FaceDetecting {
    func detectFaces(in image: GrayImage) async throws -> [FaceObservation]
}

public struct FixedFaceDetector: FaceDetecting {
    public var faces: [FaceObservation]

    public init(faces: [FaceObservation]) {
        self.faces = faces
    }

    public func detectFaces(in image: GrayImage) async throws -> [FaceObservation] {
        faces
    }
}
