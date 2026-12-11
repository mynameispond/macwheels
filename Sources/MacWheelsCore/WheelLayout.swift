import CoreGraphics

public enum WheelSlot: Int, Codable, CaseIterable, Identifiable, Sendable {
    case up, upRight, right, downRight, down, downLeft, left, upLeft

    public var id: Self { self }
    public var angle: Double { Double(rawValue) * .pi / 4 }

    public var label: String {
        switch self {
        case .up: "Up"
        case .upRight: "Up right"
        case .right: "Right"
        case .downRight: "Down right"
        case .down: "Down"
        case .downLeft: "Down left"
        case .left: "Left"
        case .upLeft: "Up left"
        }
    }

    public var symbol: String {
        switch self {
        case .up: "arrow.up"
        case .upRight: "arrow.up.right"
        case .right: "arrow.right"
        case .downRight: "arrow.down.right"
        case .down: "arrow.down"
        case .downLeft: "arrow.down.left"
        case .left: "arrow.left"
        case .upLeft: "arrow.up.left"
        }
    }
}

public struct WheelLayout: Equatable {
    public static let maximumRadius: CGFloat = 214
    public static let padding: CGFloat = 18
    public static let sectorHalfAngle: Double = .pi / 8 - .pi / 100

    public let center: CGPoint
    public let radius: CGFloat

    public init(center: CGPoint, radius: CGFloat) {
        self.center = center
        self.radius = radius
    }

    public var innerRadius: CGFloat { radius * 0.36 }

    public static func centered(at point: CGPoint, on displays: [CGRect]) -> Self? {
        guard let display = displays.first(where: { $0.contains(point) }) else {
            return nil
        }
        let radius = min(maximumRadius, min(display.width, display.height) / 2 - padding)
        guard radius > 0 else { return nil }
        return Self(center: CGPoint(x: display.midX, y: display.midY), radius: radius)
    }

    public static func flipVertically(_ frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    public func appKitFrame(primaryTop: CGFloat) -> CGRect {
        let extent = radius + Self.padding
        let frame = CGRect(x: center.x - extent, y: center.y - extent, width: extent * 2, height: extent * 2)
        return Self.flipVertically(frame, primaryTop: primaryTop)
    }

    public func slot(at point: CGPoint) -> WheelSlot? {
        slot(at: point, scale: 1)
    }

    func slot(at point: CGPoint, scale: CGFloat) -> WheelSlot? {
        guard scale > 0 else { return nil }
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distanceSquared = dx * dx + dy * dy
        let inner = innerRadius * scale
        let outer = radius * scale
        guard distanceSquared >= inner * inner, distanceSquared <= outer * outer else {
            return nil
        }

        let angle = atan2(Double(dx), Double(-dy))
        return WheelSlot.allCases.first {
            abs((angle - $0.angle).remainder(dividingBy: 2 * .pi)) <= Self.sectorHalfAngle
        }
    }
}
