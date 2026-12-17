import Foundation

public struct SharpnessMap: Equatable, Sendable {
    public var columns: Int
    public var rows: Int
    public var tileVariance: [Double]
    public var sharpest: Double
    public var subjectMean: Double
    public var backgroundMean: Double
    public var ratio: Double
}

enum SubjectMask {
    /// Unit-square rect, origin bottom-left.
    case rectangle(NormRect)
    /// Inner half of the grid. Used when no usable subject box is known.
    case centralBand
}

enum Sharpness {
    /// Variance of the Laplacian over a grid. One pass, no full-size intermediate buffer.
    static func measure(image: GrayImage, columns: Int, rows: Int, subject: SubjectMask) -> SharpnessMap {
        let cols = max(1, columns)
        let rows = max(1, rows)
        let tileCount = cols * rows
        let width = image.width
        let height = image.height
        guard width >= 3, height >= 3 else {
            return SharpnessMap(
                columns: cols,
                rows: rows,
                tileVariance: [Double](repeating: 0, count: tileCount),
                sharpest: 0,
                subjectMean: 0,
                backgroundMean: 0,
                ratio: 1
            )
        }

        var sum = [Double](repeating: 0, count: tileCount)
        var sumSquares = [Double](repeating: 0, count: tileCount)
        var count = [Int](repeating: 0, count: tileCount)

        image.pixels.withUnsafeBufferPointer { buffer in
            for y in 1..<(height - 1) {
                let row = y * width
                for x in 1..<(width - 1) {
                    let index = row + x
                    let center = Double(buffer[index])
                    let lap = Double(buffer[index - width])
                        + Double(buffer[index + width])
                        + Double(buffer[index - 1])
                        + Double(buffer[index + 1])
                        - 4 * center
                    let tx = min(cols - 1, x * cols / width)
                    let ty = min(rows - 1, y * rows / height)
                    let tile = ty * cols + tx
                    sum[tile] += lap
                    sumSquares[tile] += lap * lap
                    count[tile] += 1
                }
            }
        }

        var variance = [Double](repeating: 0, count: tileCount)
        for tile in 0..<tileCount where count[tile] > 0 {
            let n = Double(count[tile])
            let mean = sum[tile] / n
            variance[tile] = max(0, sumSquares[tile] / n - mean * mean)
        }

        var subjectValues: [Double] = []
        var backgroundValues: [Double] = []
        subjectValues.reserveCapacity(tileCount)
        backgroundValues.reserveCapacity(tileCount)
        for ty in 0..<rows {
            for tx in 0..<cols {
                let tile = ty * cols + tx
                guard count[tile] > 0 else { continue }
                if tileIsSubject(tx: tx, ty: ty, columns: cols, rows: rows, subject: subject) {
                    subjectValues.append(variance[tile])
                } else {
                    backgroundValues.append(variance[tile])
                }
            }
        }

        // If the mask covers everything, the background is the same population.
        if backgroundValues.isEmpty { backgroundValues = subjectValues }
        if subjectValues.isEmpty { subjectValues = backgroundValues }

        let subjectMean = MathSupport.mean(subjectValues)
        let backgroundMean = MathSupport.mean(backgroundValues)
        let ratio: Double
        if backgroundMean < 1 {
            ratio = subjectMean >= 1 ? 5 : 1
        } else {
            ratio = subjectMean / backgroundMean
        }

        return SharpnessMap(
            columns: cols,
            rows: rows,
            tileVariance: variance,
            sharpest: variance.max() ?? 0,
            subjectMean: subjectMean,
            backgroundMean: backgroundMean,
            ratio: ratio
        )
    }

    static func faceVariance(image: GrayImage, rect: NormRect) -> Double {
        let clamped = rect.clampedToUnitSquare()
        let x0 = max(1, Int(clamped.x * Double(image.width)))
        let y0 = max(1, Int(clamped.y * Double(image.height)))
        let x1 = min(image.width - 1, Int(clamped.maxX * Double(image.width)))
        let y1 = min(image.height - 1, Int(clamped.maxY * Double(image.height)))
        guard x1 - x0 >= 2, y1 - y0 >= 2 else { return 0 }

        var sum = 0.0
        var sumSquares = 0.0
        var n = 0
        let width = image.width
        image.pixels.withUnsafeBufferPointer { buffer in
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let index = y * width + x
                    let center = Double(buffer[index])
                    let lap = Double(buffer[index - width])
                        + Double(buffer[index + width])
                        + Double(buffer[index - 1])
                        + Double(buffer[index + 1])
                        - 4 * center
                    sum += lap
                    sumSquares += lap * lap
                    n += 1
                }
            }
        }
        guard n > 0 else { return 0 }
        let mean = sum / Double(n)
        return max(0, sumSquares / Double(n) - mean * mean)
    }

    private static func tileIsSubject(tx: Int, ty: Int, columns: Int, rows: Int, subject: SubjectMask) -> Bool {
        switch subject {
        case .rectangle(let rect):
            let cx = (Double(tx) + 0.5) / Double(columns)
            let cy = (Double(ty) + 0.5) / Double(rows)
            return rect.contains(x: cx, y: cy)
        case .centralBand:
            let marginX = columns / 4
            let marginY = rows / 4
            let maxX = max(marginX + 1, columns - marginX)
            let maxY = max(marginY + 1, rows - marginY)
            return tx >= marginX && tx < maxX && ty >= marginY && ty < maxY
        }
    }
}
