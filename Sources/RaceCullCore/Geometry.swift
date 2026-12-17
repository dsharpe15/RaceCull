import Foundation

/// A point in a unit square. Origin is the bottom-left, matching Vision.
public struct NormPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A rectangle in a unit square. Origin is the bottom-left, matching Vision.
public struct NormRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var area: Double { max(0, width) * max(0, height) }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px <= maxX && py >= y && py <= maxY
    }

    /// Grows the rect around its center. `factor` of 1 leaves it unchanged.
    public func expanded(by factor: Double) -> NormRect {
        let scale = max(factor, 0)
        let dw = width * (scale - 1) / 2
        let dh = height * (scale - 1) / 2
        return NormRect(x: x - dw, y: y - dh, width: width + dw * 2, height: height + dh * 2)
    }

    public func clampedToUnitSquare() -> NormRect {
        let x0 = MathSupport.clamp(x)
        let y0 = MathSupport.clamp(y)
        let x1 = MathSupport.clamp(maxX)
        let y1 = MathSupport.clamp(maxY)
        return NormRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }
}
