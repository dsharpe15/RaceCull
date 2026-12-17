import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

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
    /// Variance of the Laplacian over a grid. One pass, no full-size intermediate buffer on the scalar path.
    /// Apple builds use Accelerate when the convolution matches this Laplacian exactly; otherwise the integer scalar path runs.
    static func measure(image: GrayImage, columns: Int, rows: Int, subject: SubjectMask) -> SharpnessMap {
        let cols = max(1, columns)
        let rows = max(1, rows)
        guard image.width >= 3, image.height >= 3 else {
            return emptyMap(columns: cols, rows: rows)
        }
        #if canImport(Accelerate)
        if let fast = measureAccelerated(image: image, columns: cols, rows: rows, subject: subject) {
            return fast
        }
        #endif
        return measureScalar(image: image, columns: cols, rows: rows, subject: subject)
    }

    /// Integer Laplacian. Each sample is an exact integer in -1020...1020, so the tile sums match the Double loop.
    static func measureScalar(image: GrayImage, columns: Int, rows: Int, subject: SubjectMask) -> SharpnessMap {
        let cols = max(1, columns)
        let rowsCount = max(1, rows)
        let width = image.width
        let height = image.height
        guard width >= 3, height >= 3 else {
            return emptyMap(columns: cols, rows: rowsCount)
        }
        let tileCount = cols * rowsCount
        var sum = [Int64](repeating: 0, count: tileCount)
        var sumSquares = [Int64](repeating: 0, count: tileCount)
        var count = [Int](repeating: 0, count: tileCount)

        image.pixels.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for y in 1..<(height - 1) {
                let row = y * width
                let up = row - width
                let down = row + width
                for x in 1..<(width - 1) {
                    let center = Int32(base[row + x])
                    let lap = Int32(base[up + x])
                        + Int32(base[down + x])
                        + Int32(base[row + x - 1])
                        + Int32(base[row + x + 1])
                        - (center << 2)
                    let tx = min(cols - 1, x * cols / width)
                    let ty = min(rowsCount - 1, y * rowsCount / height)
                    let tile = ty * cols + tx
                    let value = Int64(lap)
                    sum[tile] += value
                    sumSquares[tile] += value * value
                    count[tile] += 1
                }
            }
        }
        return reduceTiles(
            columns: cols,
            rows: rowsCount,
            sum: sum,
            sumSquares: sumSquares,
            count: count,
            subject: subject
        )
    }

    static func faceVariance(image: GrayImage, rect: NormRect) -> Double {
        let clamped = rect.clampedToUnitSquare()
        let x0 = max(1, Int(clamped.x * Double(image.width)))
        let y0 = max(1, Int(clamped.y * Double(image.height)))
        let x1 = min(image.width - 1, Int(clamped.maxX * Double(image.width)))
        let y1 = min(image.height - 1, Int(clamped.maxY * Double(image.height)))
        guard x1 - x0 >= 2, y1 - y0 >= 2 else { return 0 }

        var sum = 0 as Int64
        var sumSquares = 0 as Int64
        var n = 0
        let width = image.width
        image.pixels.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for y in y0..<y1 {
                let row = y * width
                for x in x0..<x1 {
                    let center = Int32(base[row + x])
                    let lap = Int32(base[row - width + x])
                        + Int32(base[row + width + x])
                        + Int32(base[row + x - 1])
                        + Int32(base[row + x + 1])
                        - (center << 2)
                    let value = Int64(lap)
                    sum += value
                    sumSquares += value * value
                    n += 1
                }
            }
        }
        guard n > 0 else { return 0 }
        let count = Double(n)
        let mean = Double(sum) / count
        return max(0, Double(sumSquares) / count - mean * mean)
    }

    private static func emptyMap(columns: Int, rows: Int) -> SharpnessMap {
        SharpnessMap(
            columns: columns,
            rows: rows,
            tileVariance: [Double](repeating: 0, count: columns * rows),
            sharpest: 0,
            subjectMean: 0,
            backgroundMean: 0,
            ratio: 1
        )
    }

    private static func reduceTiles(
        columns: Int,
        rows: Int,
        sum: [Int64],
        sumSquares: [Int64],
        count: [Int],
        subject: SubjectMask
    ) -> SharpnessMap {
        let tileCount = columns * rows
        var variance = [Double](repeating: 0, count: tileCount)
        for tile in 0..<tileCount where count[tile] > 0 {
            let n = Double(count[tile])
            let mean = Double(sum[tile]) / n
            variance[tile] = max(0, Double(sumSquares[tile]) / n - mean * mean)
        }

        var subjectValues: [Double] = []
        var backgroundValues: [Double] = []
        subjectValues.reserveCapacity(tileCount)
        backgroundValues.reserveCapacity(tileCount)
        for ty in 0..<rows {
            for tx in 0..<columns {
                let tile = ty * columns + tx
                guard count[tile] > 0 else { continue }
                if tileIsSubject(tx: tx, ty: ty, columns: columns, rows: rows, subject: subject) {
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
            columns: columns,
            rows: rows,
            tileVariance: variance,
            sharpest: variance.max() ?? 0,
            subjectMean: subjectMean,
            backgroundMean: backgroundMean,
            ratio: ratio
        )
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

#if canImport(Accelerate)
extension Sharpness {
    /// Hardware Laplacian. Returns nil when the float convolution disagrees with the integer kernel,
    /// so a bad edge mode cannot change a tier. Tile math then matches `measureScalar`.
    static func measureAccelerated(image: GrayImage, columns: Int, rows: Int, subject: SubjectMask) -> SharpnessMap? {
        let width = image.width
        let height = image.height
        let cols = max(1, columns)
        let rowsCount = max(1, rows)
        guard width >= 3, height >= 3 else { return nil }
        let pixelCount = width * height
        // Float buffers for a 4000px thumbnail are about 128 MB. Larger frames stay on the scalar path.
        guard pixelCount <= 8_000_000 else { return nil }

        var floats = [Float](repeating: 0, count: pixelCount)
        let converted: Bool = image.pixels.withUnsafeBufferPointer { source in
            floats.withUnsafeMutableBufferPointer { destination in
                guard let sourceBase = source.baseAddress, let destinationBase = destination.baseAddress else {
                    return false
                }
                vDSP_vfltu8(sourceBase, 1, destinationBase, 1, vDSP_Length(pixelCount))
                return true
            }
        }
        guard converted else { return nil }

        var laplacian = [Float](repeating: 0, count: pixelCount)
        var kernel: [Float] = [
            0, 1, 0,
            1, -4, 1,
            0, 1, 0
        ]
        let rowBytes = width * MemoryLayout<Float>.stride
        let error: vImage_Error = floats.withUnsafeMutableBufferPointer { source in
            laplacian.withUnsafeMutableBufferPointer { destination in
                guard let sourceBase = source.baseAddress, let destinationBase = destination.baseAddress else {
                    return kvImageNullPointerArgument
                }
                var sourceBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(sourceBase),
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: rowBytes
                )
                var destinationBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(destinationBase),
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: rowBytes
                )
                return kernel.withUnsafeBufferPointer { kernelBuffer in
                    guard let kernelBase = kernelBuffer.baseAddress else { return kvImageNullPointerArgument }
                    // PlanarF takes a background color and flags. It has no divisor and no bias.
                    // Bias is vImageConvolveWithBias_PlanarF. Edge-extend ignores the background color,
                    // and the kernel already encodes center * -4, so a bias would change the Laplacian.
                    return vImageConvolve_PlanarF(
                        &sourceBuffer,
                        &destinationBuffer,
                        nil,
                        vImagePixelCount(0),
                        vImagePixelCount(0),
                        kernelBase,
                        UInt32(3),
                        UInt32(3),
                        Pixel_F(0),
                        vImage_Flags(kvImageEdgeExtend)
                    )
                }
            }
        }
        guard error == kvImageNoError else { return nil }
        guard convolutionMatchesIntegerLaplacian(pixels: image.pixels, laplacian: laplacian, width: width, height: height) else {
            return nil
        }

        let tileCount = cols * rowsCount
        var sum = [Int64](repeating: 0, count: tileCount)
        var sumSquares = [Int64](repeating: 0, count: tileCount)
        var count = [Int](repeating: 0, count: tileCount)
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let lap = Int64(laplacian[row + x].rounded())
                let tx = min(cols - 1, x * cols / width)
                let ty = min(rowsCount - 1, y * rowsCount / height)
                let tile = ty * cols + tx
                sum[tile] += lap
                sumSquares[tile] += lap * lap
                count[tile] += 1
            }
        }
        return reduceTiles(
            columns: cols,
            rows: rowsCount,
            sum: sum,
            sumSquares: sumSquares,
            count: count,
            subject: subject
        )
    }

    /// A few interior pixels must match `p[up]+p[down]+p[left]+p[right]-4p`. Otherwise the caller uses the scalar path.
    private static func convolutionMatchesIntegerLaplacian(pixels: [UInt8], laplacian: [Float], width: Int, height: Int) -> Bool {
        guard pixels.count == width * height, laplacian.count == pixels.count else { return false }
        var probes = [
            width + 1,
            (height / 2) * width + (width / 2),
            (height - 2) * width + (width - 2)
        ]
        if width > 4, height > 4 {
            probes.append((height / 3) * width + (width / 4))
        }
        for index in probes {
            let x = index % width
            let y = index / width
            guard x >= 1, y >= 1, x < width - 1, y < height - 1 else { continue }
            let center = Int32(pixels[index])
            let expect = Int32(pixels[index - width])
                + Int32(pixels[index + width])
                + Int32(pixels[index - 1])
                + Int32(pixels[index + 1])
                - (center << 2)
            let got = Int32(laplacian[index].rounded())
            if got != expect { return false }
        }
        return true
    }
}
#endif
