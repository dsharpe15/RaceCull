import Foundation

public struct TrainingExample: Equatable, Sendable {
    public var inputs: [Double]
    public var isKeeper: Bool

    public init(inputs: [Double], isKeeper: Bool) {
        self.inputs = inputs
        self.isKeeper = isKeeper
    }
}

public struct TrainingReport: Equatable, Sendable {
    public var model: GradeModel
    public var holdoutAccuracy: Double
    public var trainCount: Int
    public var holdoutCount: Int
    public var keeperCount: Int
    public var rejectCount: Int
}

public enum TrainError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case notEnoughSamples(keepers: Int, rejects: Int, minimumPerClass: Int)
    case featureWidthMismatch

    public var description: String {
        switch self {
        case .notEnoughSamples(let keepers, let rejects, let minimum):
            return "Need at least \(minimum) keepers and \(minimum) rejects to train. Found \(keepers) keepers and \(rejects) rejects."
        case .featureWidthMismatch:
            return "Every training photo must have the same \(GradeModel.featureNames.count) features."
        }
    }

    public var errorDescription: String? { description }
}

public enum LogisticTrainer {
    public static let minimumPerClass = 8

    /// On-device logistic regression with a stratified holdout. No external ML library.
    public static func fit(
        _ rows: [TrainingExample],
        seed: UInt64 = 42,
        holdoutFraction: Double = 0.2,
        epochs: Int = 500,
        learningRate: Double = 0.2,
        l2: Double = 0.001
    ) throws -> TrainingReport {
        let width = GradeModel.featureNames.count
        guard rows.allSatisfy({ $0.inputs.count == width }) else {
            throw TrainError.featureWidthMismatch
        }
        let keepers = rows.filter(\.isKeeper)
        let rejects = rows.filter { !$0.isKeeper }
        guard keepers.count >= minimumPerClass, rejects.count >= minimumPerClass else {
            throw TrainError.notEnoughSamples(
                keepers: keepers.count,
                rejects: rejects.count,
                minimumPerClass: minimumPerClass
            )
        }

        var rng = SplitMix64(state: seed == 0 ? 0x123456789 : seed)
        let keeperSplit = split(keepers, fraction: holdoutFraction, rng: &rng)
        let rejectSplit = split(rejects, fraction: holdoutFraction, rng: &rng)
        let train = keeperSplit.train + rejectSplit.train
        let holdout = keeperSplit.holdout + rejectSplit.holdout

        let (mean, std) = standardizeStats(train.map(\.inputs), width: width)
        var weights = [Double](repeating: 0, count: width)
        var bias = 0.0
        let trainCount = Double(train.count)

        for _ in 0..<epochs {
            var weightGradient = [Double](repeating: 0, count: width)
            var biasGradient = 0.0
            for row in train {
                let x = standardized(row.inputs, mean: mean, std: std)
                var z = bias
                for index in 0..<width { z += weights[index] * x[index] }
                let error = MathSupport.sigmoid(z) - (row.isKeeper ? 1 : 0)
                biasGradient += error
                for index in 0..<width {
                    weightGradient[index] += error * x[index]
                }
            }
            for index in 0..<width {
                weights[index] -= learningRate * (weightGradient[index] / trainCount + l2 * weights[index])
            }
            bias -= learningRate * biasGradient / trainCount
        }

        var correct = 0
        for row in holdout {
            let x = standardized(row.inputs, mean: mean, std: std)
            var z = bias
            for index in 0..<width { z += weights[index] * x[index] }
            let predictedKeeper = MathSupport.sigmoid(z) >= 0.5
            if predictedKeeper == row.isKeeper { correct += 1 }
        }
        let accuracy = holdout.isEmpty ? 0 : Double(correct) / Double(holdout.count)
        let formatter = ISO8601DateFormatter()
        let model = GradeModel(
            featureNames: GradeModel.featureNames,
            weights: weights,
            bias: bias,
            mean: mean,
            std: std,
            holdoutAccuracy: accuracy,
            trainedAt: formatter.string(from: Date()),
            trainCount: train.count,
            holdoutCount: holdout.count,
            keeperCount: keepers.count,
            rejectCount: rejects.count
        )
        return TrainingReport(
            model: model,
            holdoutAccuracy: accuracy,
            trainCount: train.count,
            holdoutCount: holdout.count,
            keeperCount: keepers.count,
            rejectCount: rejects.count
        )
    }

    private static func split(
        _ rows: [TrainingExample],
        fraction: Double,
        rng: inout SplitMix64
    ) -> (train: [TrainingExample], holdout: [TrainingExample]) {
        var shuffled = rows
        rng.shuffle(&shuffled)
        let holdoutCount = min(shuffled.count - 1, max(1, Int((Double(shuffled.count) * fraction).rounded())))
        return (Array(shuffled.dropFirst(holdoutCount)), Array(shuffled.prefix(holdoutCount)))
    }

    private static func standardizeStats(_ rows: [[Double]], width: Int) -> (mean: [Double], std: [Double]) {
        var mean = [Double](repeating: 0, count: width)
        guard !rows.isEmpty else {
            return (mean, [Double](repeating: 1, count: width))
        }
        for row in rows {
            for index in 0..<width { mean[index] += row[index] }
        }
        let n = Double(rows.count)
        for index in 0..<width { mean[index] /= n }
        var variance = [Double](repeating: 0, count: width)
        for row in rows {
            for index in 0..<width {
                let delta = row[index] - mean[index]
                variance[index] += delta * delta
            }
        }
        var std = [Double](repeating: 1, count: width)
        for index in 0..<width {
            let value = MathSupport.squareRoot(variance[index] / n)
            std[index] = value > 1e-8 ? value : 1
        }
        return (mean, std)
    }

    private static func standardized(_ row: [Double], mean: [Double], std: [Double]) -> [Double] {
        row.indices.map { index in (row[index] - mean[index]) / std[index] }
    }
}

struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func shuffle<T>(_ values: inout [T]) {
        guard values.count > 1 else { return }
        for index in stride(from: values.count - 1, through: 1, by: -1) {
            let swap = Int(next() % UInt64(index + 1))
            values.swapAt(index, swap)
        }
    }
}
