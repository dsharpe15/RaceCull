import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum MathSupport {
    static func clamp(_ value: Double, _ low: Double = 0, _ high: Double = 1) -> Double {
        min(high, max(low, value))
    }

    static func sigmoid(_ z: Double) -> Double {
        if z > 40 { return 1 }
        if z < -40 { return 0 }
        if z >= 0 {
            let e = exp(-z)
            return 1 / (1 + e)
        }
        let e = exp(z)
        return e / (1 + e)
    }

    static func mean(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    static func squareRoot(_ value: Double) -> Double {
        sqrt(max(0, value))
    }
}
