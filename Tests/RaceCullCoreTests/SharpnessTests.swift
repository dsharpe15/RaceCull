import XCTest
@testable import RaceCullCore

final class SharpnessTests: XCTestCase {
    func testScalarLaplacianMatchesTheDoubleReference() {
        let images = [
            flat(width: 32, height: 24, value: 140),
            ramp(width: 48, height: 36),
            checker(width: 40, height: 30, cell: 2),
            checker(width: 17, height: 13, cell: 1),
            random(width: 64, height: 48, seed: 0xC0FFEE),
            flat(width: 2, height: 2, value: 9)
        ]
        let subjects: [SubjectMask] = [
            .centralBand,
            .rectangle(NormRect(x: 0.2, y: 0.25, width: 0.4, height: 0.35))
        ]
        for image in images {
            for subject in subjects {
                let scalar = Sharpness.measureScalar(image: image, columns: 8, rows: 6, subject: subject)
                let reference = referenceMeasure(image: image, columns: 8, rows: 6, subject: subject)
                XCTAssertEqual(scalar, reference)
                XCTAssertEqual(Sharpness.measure(image: image, columns: 8, rows: 6, subject: subject), scalar)
            }
        }
    }

    func testFaceVarianceMatchesTheDoubleReference() {
        let image = random(width: 50, height: 40, seed: 99)
        let rects = [
            NormRect(x: 0.1, y: 0.2, width: 0.5, height: 0.4),
            NormRect(x: 0, y: 0, width: 1, height: 1),
            NormRect(x: 0.9, y: 0.9, width: 0.2, height: 0.2)
        ]
        for rect in rects {
            XCTAssertEqual(Sharpness.faceVariance(image: image, rect: rect), referenceFaceVariance(image: image, rect: rect))
        }
    }

    func testAcceleratedLaplacianMatchesScalarWhenAvailable() {
        #if canImport(Accelerate)
        let image = random(width: 96, height: 72, seed: 7)
        let scalar = Sharpness.measureScalar(image: image, columns: 8, rows: 6, subject: .centralBand)
        let fast = Sharpness.measureAccelerated(image: image, columns: 8, rows: 6, subject: .centralBand)
        XCTAssertNotNil(fast)
        XCTAssertEqual(fast, scalar)
        #else
        XCTAssertEqual(
            Sharpness.measure(image: checker(width: 24, height: 18, cell: 3), columns: 8, rows: 6, subject: .centralBand),
            Sharpness.measureScalar(image: checker(width: 24, height: 18, cell: 3), columns: 8, rows: 6, subject: .centralBand)
        )
        #endif
    }

    private func referenceMeasure(image: GrayImage, columns: Int, rows: Int, subject: SubjectMask) -> SharpnessMap {
        let cols = max(1, columns)
        let rowCount = max(1, rows)
        let width = image.width
        let height = image.height
        let tileCount = cols * rowCount
        guard width >= 3, height >= 3 else {
            return SharpnessMap(
                columns: cols,
                rows: rowCount,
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
                    let ty = min(rowCount - 1, y * rowCount / height)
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
        for ty in 0..<rowCount {
            for tx in 0..<cols {
                let tile = ty * cols + tx
                guard count[tile] > 0 else { continue }
                if referenceSubject(tx: tx, ty: ty, columns: cols, rows: rowCount, subject: subject) {
                    subjectValues.append(variance[tile])
                } else {
                    backgroundValues.append(variance[tile])
                }
            }
        }
        if backgroundValues.isEmpty { backgroundValues = subjectValues }
        if subjectValues.isEmpty { subjectValues = backgroundValues }
        let subjectMean = subjectValues.reduce(0, +) / Double(subjectValues.count)
        let backgroundMean = backgroundValues.reduce(0, +) / Double(backgroundValues.count)
        let ratio: Double
        if backgroundMean < 1 {
            ratio = subjectMean >= 1 ? 5 : 1
        } else {
            ratio = subjectMean / backgroundMean
        }
        return SharpnessMap(
            columns: cols,
            rows: rowCount,
            tileVariance: variance,
            sharpest: variance.max() ?? 0,
            subjectMean: subjectMean,
            backgroundMean: backgroundMean,
            ratio: ratio
        )
    }

    private func referenceFaceVariance(image: GrayImage, rect: NormRect) -> Double {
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

    private func referenceSubject(tx: Int, ty: Int, columns: Int, rows: Int, subject: SubjectMask) -> Bool {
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

    private func flat(width: Int, height: Int, value: UInt8) -> GrayImage {
        GrayImage.filled(width: width, height: height, value: value)
    }

    private func ramp(width: Int, height: Int) -> GrayImage {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                pixels[y * width + x] = UInt8((x * 200 / max(width - 1, 1) + y) % 256)
            }
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    private func checker(width: Int, height: Int, cell: Int) -> GrayImage {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let step = max(1, cell)
        for y in 0..<height {
            for x in 0..<width {
                let on = ((x / step) + (y / step)) % 2 == 0
                pixels[y * width + x] = on ? 220 : 30
            }
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    private func random(width: Int, height: Int, seed: UInt64) -> GrayImage {
        var state = seed == 0 ? 1 : seed
        var pixels = [UInt8](repeating: 0, count: width * height)
        for index in pixels.indices {
            state = state &* 6364136223846793005 &+ 1
            pixels[index] = UInt8(truncatingIfNeeded: state >> 33)
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }
}
