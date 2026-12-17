import CoreGraphics
import Foundation
import RaceCullCore
import Vision

/// Apple Vision adapter. The package never imports Vision; tests pass faces in directly.
/// The iOS 26 SDK also defines `Vision.FaceObservation`, so these signatures name the package type.
final class VisionFaceDetector: FaceDetecting {
    let image: CGImage

    init(image: CGImage) {
        self.image = image
    }

    func detectFaces(in image: GrayImage) async throws -> [RaceCullCore.FaceObservation] {
        try Self.detect(in: self.image)
    }

    static func detect(in image: CGImage) throws -> [RaceCullCore.FaceObservation] {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        let landmarks = VNDetectFaceLandmarksRequest()
        let quality = VNDetectFaceCaptureQualityRequest()
        try handler.perform([landmarks, quality])
        let boxes = landmarks.results ?? []
        let qualities = quality.results ?? []
        return boxes.map { observation in
            convert(observation, captureQuality: matchingQuality(for: observation, among: qualities))
        }
    }

    private static func matchingQuality(for face: VNFaceObservation, among others: [VNFaceObservation]) -> Float? {
        let target = CGPoint(x: face.boundingBox.midX, y: face.boundingBox.midY)
        let match = others.min { lhs, rhs in
            distance(lhs.boundingBox, target) < distance(rhs.boundingBox, target)
        }
        guard let match, distance(match.boundingBox, target) < 0.08 else {
            return face.faceCaptureQuality
        }
        return match.faceCaptureQuality ?? face.faceCaptureQuality
    }

    private static func distance(_ box: CGRect, _ point: CGPoint) -> CGFloat {
        let dx = box.midX - point.x
        let dy = box.midY - point.y
        return (dx * dx + dy * dy).squareRoot()
    }

    private static func convert(_ observation: VNFaceObservation, captureQuality: Float?) -> RaceCullCore.FaceObservation {
        let box = observation.boundingBox
        let landmarks = observation.landmarks
        return RaceCullCore.FaceObservation(
            boundingBox: NormRect(
                x: Double(box.origin.x),
                y: Double(box.origin.y),
                width: Double(box.width),
                height: Double(box.height)
            ),
            yawRadians: observation.yaw?.doubleValue,
            rollRadians: observation.roll?.doubleValue,
            captureQuality: captureQuality.map(Double.init),
            landmarks: FaceLandmarks(
                leftEye: points(landmarks?.leftEye),
                rightEye: points(landmarks?.rightEye),
                leftPupil: firstPoint(landmarks?.leftPupil),
                rightPupil: firstPoint(landmarks?.rightPupil),
                nose: points(landmarks?.nose),
                outerLips: points(landmarks?.outerLips),
                faceContour: points(landmarks?.faceContour)
            )
        )
    }

    private static func points(_ region: VNFaceLandmarkRegion2D?) -> [NormPoint] {
        guard let region else { return [] }
        return region.normalizedPoints.map { NormPoint(x: Double($0.x), y: Double($0.y)) }
    }

    private static func firstPoint(_ region: VNFaceLandmarkRegion2D?) -> NormPoint? {
        points(region).first
    }
}
