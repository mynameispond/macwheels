import Testing
@testable import MacWheelsCore

struct WheelMotionTests {
    @Test func openingMatchesElasticOutAndFadesWithoutOscillating() {
        let motion = WheelMotion(opening: true, from: .collapsed, start: 0, reduceMotion: false)

        #expect(motion.duration == 0.5)
        #expect(motion.frame(at: 0) == .collapsed)
        #expect(abs(motion.frame(at: 0.125).scale - 1.088_388_347_648) < 0.000_001)
        #expect(abs(motion.frame(at: 0.25).scale - 0.984_375) < 0.000_001)
        #expect(motion.frame(at: 0.1).opacity < motion.frame(at: 0.2).opacity)
        #expect(motion.frame(at: 0.5) == .expanded)
    }

    @Test func reversalUsesTheCurrentScaleAndOpacity() {
        let opening = WheelMotion(opening: true, from: .collapsed, start: 0, reduceMotion: false)
        let openedPartway = opening.frame(at: 0.07)
        let closing = WheelMotion(opening: false, from: openedPartway, start: 0.07, reduceMotion: false)
        #expect(closing.frame(at: 0.07) == openedPartway)
        #expect(closing.duration == 0.16)
        #expect(closing.frame(at: 0.3) == .collapsed)

        let closedPartway = closing.frame(at: 0.14)
        let reopening = WheelMotion(opening: true, from: closedPartway, start: 0.14, reduceMotion: false)
        #expect(reopening.frame(at: 0.14) == closedPartway)
        #expect(reopening.frame(at: 0.7) == .expanded)
    }

    @Test func reduceMotionUsesOnlyTheShortFade() {
        let motion = WheelMotion(opening: true, from: .collapsed, start: 0, reduceMotion: true)
        #expect(motion.duration == 0.07)
        #expect(motion.frame(at: 0).scale == 1)
        #expect(motion.frame(at: 0.04).scale == 1)
        #expect(motion.frame(at: 0.04).opacity > 0)
        #expect(motion.frame(at: 0.04).opacity < 1)
    }
}
