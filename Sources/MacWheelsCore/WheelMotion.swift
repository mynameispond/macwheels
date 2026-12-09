import Foundation

public struct WheelMotion {
    public struct Frame: Equatable, Sendable {
        public let scale: CGFloat
        public let opacity: CGFloat

        public static let collapsed = Self(scale: 0.5, opacity: 0)
        public static let expanded = Self(scale: 1, opacity: 1)
    }

    public let opening: Bool
    public let duration: TimeInterval

    private let from: Frame
    private let start: TimeInterval
    private let reduceMotion: Bool
    private var target: Frame { opening ? .expanded : .collapsed }

    public init(opening: Bool, from: Frame, start: TimeInterval, reduceMotion: Bool) {
        self.opening = opening
        self.from = from
        self.start = start
        self.reduceMotion = reduceMotion
        duration = reduceMotion ? 0.07 : (opening ? 0.5 : 0.16)
    }

    public func isFinished(at time: TimeInterval) -> Bool {
        time - start >= duration
    }

    public func frame(at time: TimeInterval) -> Frame {
        let elapsed = max(0, time - start)
        let progress = min(1, elapsed / duration)
        let scale: CGFloat
        let fade: CGFloat

        if reduceMotion {
            scale = 1
            fade = progress * progress * (3 - 2 * progress)
        } else if opening {
            // Elastic Out with amplitude 1 and period 0.5, in normalized time.
            let elastic = progress == 1 ? 1 : 1 - exp2(-10 * progress) * cos(4 * .pi * progress)
            scale = from.scale + (target.scale - from.scale) * elastic
            fade = 1 - pow(1 - min(1, elapsed / 0.2), 3)
        } else {
            let eased = progress * progress
            scale = from.scale + (target.scale - from.scale) * eased
            fade = eased
        }

        return Frame(scale: scale, opacity: from.opacity + (target.opacity - from.opacity) * fade)
    }
}
