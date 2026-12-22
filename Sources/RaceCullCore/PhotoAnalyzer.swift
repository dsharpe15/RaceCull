import Foundation

public enum PhotoAnalyzer {
    public static func analyze(image: GrayImage, faces: [FaceObservation], config: CullConfig) -> PhotoFeatures {
        let exposure = ExposureMeter.measure(
            image: image,
            highlightCutoff: config.highlightCutoff,
            shadowCutoff: config.shadowCutoff
        )
        guard !faces.isEmpty else {
            return features(
                image: image,
                face: nil,
                exposure: exposure,
                faceCount: 0,
                config: config
            )
        }

        // Score every detected face and keep the one that earns the highest tier.
        // Ties go to the sharper face, then the larger face, then a stable box order.
        var best: PhotoFeatures?
        var bestFace: FaceObservation?
        for face in faces {
            let scored = features(
                image: image,
                face: face,
                exposure: exposure,
                faceCount: faces.count,
                config: config
            )
            if best == nil || isBetter(scored, face: face, than: best!, face: bestFace!, config: config) {
                best = scored
                bestFace = face
            }
        }
        return best!
    }

    public static func analyze(image: GrayImage, detector: FaceDetecting, config: CullConfig) async throws -> PhotoFeatures {
        let faces = try await detector.detectFaces(in: image)
        return analyze(image: image, faces: faces, config: config)
    }

    static func frontalScore(yawRadians: Double?, rollRadians: Double?) -> Double {
        guard let yawRadians else { return 0 }
        let yawDegrees = abs(yawRadians) * 180 / .pi
        let rollDegrees = abs(rollRadians ?? 0) * 180 / .pi
        let yawScore = MathSupport.clamp(1 - yawDegrees / 45)
        let rollScore = MathSupport.clamp(1 - max(0, rollDegrees - 15) / 40)
        return yawScore * rollScore
    }

    static func isEdgeCut(_ rect: NormRect, margin: Double) -> Bool {
        rect.x <= margin || rect.y <= margin || rect.maxX >= 1 - margin || rect.maxY >= 1 - margin
    }

    static func isBlocked(_ face: FaceObservation) -> Bool {
        guard let landmarks = face.landmarks else { return true }
        let hasNose = !landmarks.nose.isEmpty
        let hasMouth = !landmarks.outerLips.isEmpty
        let hasEye = !landmarks.leftEye.isEmpty || !landmarks.rightEye.isEmpty
        return !hasNose && !hasMouth && !hasEye
    }

    static func eyesAreOpen(_ landmarks: FaceLandmarks?, minimumAspect: Double) -> Bool {
        guard let landmarks else { return false }
        return eyeIsOpen(points: landmarks.leftEye, pupil: landmarks.leftPupil, minimumAspect: minimumAspect)
            && eyeIsOpen(points: landmarks.rightEye, pupil: landmarks.rightPupil, minimumAspect: minimumAspect)
    }

    /// Highest tier wins. Same tier: sharper face, then larger face, then left-to-right, then bottom-to-top.
    static func isBetter(
        _ candidate: PhotoFeatures,
        face candidateFace: FaceObservation,
        than incumbent: PhotoFeatures,
        face incumbentFace: FaceObservation,
        config: CullConfig
    ) -> Bool {
        let candidateRank = tierRank(TierClassifier.classify(candidate, config: config).tier)
        let incumbentRank = tierRank(TierClassifier.classify(incumbent, config: config).tier)
        if candidateRank != incumbentRank { return candidateRank > incumbentRank }
        if candidate.faceSharpness != incumbent.faceSharpness {
            return candidate.faceSharpness > incumbent.faceSharpness
        }
        if candidate.faceSize != incumbent.faceSize {
            return candidate.faceSize > incumbent.faceSize
        }
        let candidateBox = candidateFace.boundingBox
        let incumbentBox = incumbentFace.boundingBox
        if candidateBox.x != incumbentBox.x { return candidateBox.x < incumbentBox.x }
        if candidateBox.y != incumbentBox.y { return candidateBox.y < incumbentBox.y }
        if candidateBox.width != incumbentBox.width { return candidateBox.width < incumbentBox.width }
        return candidateBox.height < incumbentBox.height
    }

    private static func features(
        image: GrayImage,
        face: FaceObservation?,
        exposure: ExposureStats,
        faceCount: Int,
        config: CullConfig
    ) -> PhotoFeatures {
        let faceBox = face?.boundingBox
        let edgeCut = faceBox.map { isEdgeCut($0, margin: config.edgeMargin) } ?? false
        let blocked = face.map(isBlocked) ?? false
        let tiny = (faceBox?.area ?? 0) < config.usableFaceMinArea

        // Measure the runner even when the face is too small for T1/T2.
        // The central band is only the fallback when the face is missing or cut off.
        let subject: SubjectMask
        if let faceBox, !edgeCut {
            subject = .rectangle(faceBox.expanded(by: 1.7).clampedToUnitSquare())
        } else {
            subject = .centralBand
        }
        let sharpness = Sharpness.measure(
            image: image,
            columns: config.gridColumns,
            rows: config.gridRows,
            subject: subject
        )
        let misfire = ExposureMeter.misfireScore(
            sharpest: sharpness.sharpest,
            sharpMinimum: config.t3MinSharpestTile,
            stdDev: exposure.stdDev,
            mean: exposure.mean
        )

        var faceSharpness = 0.0
        var frontal = 0.0
        var bothEyes = false
        var faceSize = 0.0
        var faceExposure = 0.0
        var yawDegrees: Double?
        var rollDegrees: Double?
        var notes: [String] = []

        if let face, let faceBox {
            faceSize = faceBox.area
            let faceLuma = ExposureMeter.meanLuma(image: image, rect: faceBox)
            faceExposure = ExposureMeter.faceExposureGoodness(faceLuma)
            let faceLap = Sharpness.faceVariance(image: image, rect: faceBox)
            if let quality = face.captureQuality {
                faceSharpness = MathSupport.clamp(quality)
            } else {
                faceSharpness = MathSupport.clamp(faceLap / max(config.sharpSaturation, 1))
            }
            yawDegrees = face.yawRadians.map { $0 * 180 / .pi }
            rollDegrees = face.rollRadians.map { $0 * 180 / .pi }
            frontal = frontalScore(yawRadians: face.yawRadians, rollRadians: face.rollRadians)
            bothEyes = eyesAreOpen(face.landmarks, minimumAspect: config.eyeMinAspect)
            if tiny { notes.append("tiny_face") }
            if edgeCut { notes.append("edge_cut") }
            if blocked { notes.append("blocked") }
            if bothEyes && frontal > 0.6 {
                notes.append("looking")
            } else if !bothEyes {
                notes.append("eyes_not_toward_camera")
            }
            if let yawDegrees, abs(yawDegrees) > config.t1MaxYawDegrees {
                notes.append("not_frontal")
            }
            if faceCount > 1 {
                notes.append("best_face")
            }
        } else {
            notes.append("no_face")
        }

        return PhotoFeatures(
            faceFound: face != nil,
            faceSharpness: faceSharpness,
            frontal: frontal,
            bothEyes: bothEyes,
            faceSize: faceSize,
            faceExposure: faceExposure,
            edgeCut: edgeCut,
            blocked: blocked,
            sharpestTile: sharpness.sharpest,
            backgroundSharpness: sharpness.backgroundMean,
            subjectBackgroundRatio: sharpness.ratio,
            meanBrightness: exposure.mean,
            highlightClip: exposure.highlightClip,
            shadowClip: exposure.shadowClip,
            misfireEmpty: misfire,
            yawDegrees: yawDegrees,
            rollDegrees: rollDegrees,
            faceCount: faceCount,
            luminanceStdDev: exposure.stdDev,
            notes: notes.joined(separator: "|")
        )
    }

    private static func tierRank(_ tier: Tier) -> Int {
        switch tier {
        case .t1, .t1Rescue: return 3
        case .t2: return 2
        case .t3: return 1
        case .reject: return 0
        }
    }

    private static func eyeIsOpen(points: [NormPoint], pupil: NormPoint?, minimumAspect: Double) -> Bool {
        if pupil != nil { return true }
        guard points.count >= 4 else { return false }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            return false
        }
        let width = maxX - minX
        guard width > 1e-6 else { return false }
        return (maxY - minY) / width >= minimumAspect
    }
}
