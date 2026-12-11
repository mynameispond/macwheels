import CoreGraphics
import Testing
@testable import MacWheelsCore

struct WheelTests {
    private let layout = WheelLayout(center: CGPoint(x: 600, y: 450), radius: 200)
    private let top = CGPoint(x: 600, y: 300)
    private let right = CGPoint(x: 750, y: 450)
    private let back = Wheel(name: "Back", actions: [.up: .init(preset: .back)])
    private let paste = Wheel(name: "Paste", actions: [.up: .init(preset: .paste)])

    @Test func directActionsRunOnceOnTheirOwnReleaseWithoutPresentingAWheel() {
        var router = WheelRouter()
        let first = Action(preset: .copy)
        let second = Action(preset: .paste)
        let firstPress = router.press(.four, action: first)
        let otherPress = router.press(.five, action: second)
        let duplicatePress = router.press(.four, action: second)
        #expect(firstPress && otherPress && duplicatePress)
        #expect(router.isCaptured(.four))
        #expect(router.presentation == nil)
        router.move(to: right)
        #expect(router.presentation == nil)

        let firstRelease = router.release(.four, at: right)
        let duplicateRelease = router.release(.four, at: right)
        let otherRelease = router.release(.five, at: top)
        #expect(firstRelease == .init(consumed: true, action: first))
        #expect(duplicateRelease == .init(consumed: false, action: nil))
        #expect(otherRelease == .init(consumed: true, action: second))
    }

    @Test func cancellationConsumesTheHeldPairAndDiscardsItsDirectAction() {
        var router = WheelRouter()
        let action = Action(preset: .copy)
        let pressed = router.press(.four, action: action)
        #expect(pressed && router.isInteracting)
        router.cancel()
        #expect(!router.isInteracting)
        let repeated = router.press(.four, action: action)
        #expect(repeated)
        let released = router.release(.four, at: top)
        #expect(released == .init(consumed: true, action: nil))
        let nextPress = router.press(.four, action: action)
        let nextRelease = router.release(.four, at: top)
        #expect(nextPress && nextRelease.action == action)
    }

    @Test func directActionAndOpenWheelHaveIndependentReleases() {
        var router = WheelRouter()
        let command = Action(preset: .copy)
        let wheelPress = router.press(.five, at: layout.center, layout: layout, wheel: back)
        let directPress = router.press(.four, action: command)
        #expect(directPress && wheelPress)
        _ = router.preparePresentation { _ in true }
        router.move(to: top)
        let directRelease = router.release(.four, at: right)
        #expect(directRelease.action == command)
        #expect(router.presentation?.selected == .up)
        let wheelRelease = router.release(.five, at: top)
        #expect(wheelRelease.action == Action(preset: .back))
    }

    @Test func cancellingAKeyboardWheelKeepsItsKeyPairAndPendingMouseAction() throws {
        var router = WheelRouter()
        let key: CGKeyCode = 0
        let shortcut = try #require(WheelHotkey(recording: .init(kind: .key, code: key, flags: 0, label: "A")))
        var wheel = back
        wheel.keyboardShortcut = shortcut
        let command = Action(preset: .copy)
        let keyboardPress = router.press(wheel, at: layout.center, layout: layout, activationFlags: 0)
        let mousePress = router.press(.four, action: command)
        #expect(keyboardPress && mousePress)
        _ = router.preparePresentation { _ in true }
        router.move(to: top)
        #expect(router.presentation?.selected == .up)

        router.cancelKeyboardSession()

        let keyboardRelease = router.releaseKey(key, at: top)
        let mouseRelease = router.release(.four, at: top)
        #expect(keyboardRelease == .init(consumed: true, action: nil))
        #expect(mouseRelease == .init(consumed: true, action: command))
    }

    @Test func hitsAllEightSlotsClockwiseFromTheTop() {
        let points = [
            top, CGPoint(x: 700, y: 350), right, CGPoint(x: 700, y: 550),
            CGPoint(x: 600, y: 600), CGPoint(x: 500, y: 550),
            CGPoint(x: 450, y: 450), CGPoint(x: 500, y: 350)
        ]
        #expect(points.map(layout.slot(at:)) == [.up, .upRight, .right, .downRight, .down, .downLeft, .left, .upLeft])
    }

    @Test func excludesHubOuterEdgeAndTheGapBetweenSlots() {
        #expect(layout.slot(at: layout.center) == nil)
        #expect(layout.slot(at: CGPoint(x: 600, y: 381)) == nil)
        #expect(layout.slot(at: CGPoint(x: 600, y: 250)) == .up)
        #expect(layout.slot(at: CGPoint(x: 600, y: 249)) == nil)
        #expect(layout.slot(at: CGPoint(x: 657.4, y: 311.4)) == nil)
    }

    @Test func centersOnTheDisplayWhereThePressStarted() throws {
        let displays = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: -1280, y: 124, width: 1280, height: 720),
            CGRect(x: 180, y: -320, width: 430, height: 320)
        ]
        let left = try #require(WheelLayout.centered(at: CGPoint(x: -100, y: 500), on: displays))
        #expect(left.center == CGPoint(x: -640, y: 484))
        #expect(left.radius == 214)
        #expect(left.appKitFrame(primaryTop: 900) == CGRect(x: -872, y: 184, width: 464, height: 464))

        let above = try #require(WheelLayout.centered(at: CGPoint(x: 550, y: -50), on: displays))
        #expect(above.center == CGPoint(x: 395, y: -160))
        #expect(above.radius == 142)
        #expect(above.appKitFrame(primaryTop: 900) == CGRect(x: 235, y: 900, width: 320, height: 320))
        #expect(WheelLayout.centered(at: CGPoint(x: -10, y: -10), on: displays) == nil)
    }

    @Test func runsTheFinalPointEvenAfterHoveringOverAnotherAction() {
        var router = WheelRouter()
        let wheel = Wheel(name: "Browser", actions: [.up: .init(preset: .back), .right: .init(preset: .forward)])
        let pressed = router.press(.four, at: layout.center, layout: layout, wheel: wheel)
        #expect(pressed)
        _ = router.preparePresentation { _ in true }
        router.move(to: top)
        #expect(router.presentation?.selected == .up)
        router.move(to: right)
        #expect(router.presentation?.selected == .right)
        let released = router.release(.four, at: top)
        #expect(released == .init(consumed: true, action: .init(preset: .back)))
        #expect(router.presentation == nil)
        let duplicateRelease = router.release(.four, at: top)
        #expect(duplicateRelease == .init(consumed: false, action: nil))
    }

    @Test func aStationaryPressOverACommandDoesNotSelectIt() {
        var router = WheelRouter()
        let pressed = router.press(.four, at: top, layout: layout, wheel: back)
        #expect(pressed)
        _ = router.preparePresentation { _ in false }
        #expect(router.presentation?.selected == nil)
        let jitter = CGPoint(x: 601, y: 301)
        router.move(to: jitter)
        #expect(router.presentation?.selected == nil)
        let released = router.release(.four, at: jitter)
        #expect(released == .init(consumed: true, action: nil))
    }

    @Test func releaseOutsideTheVisibleWheelCancelsDuringOpening() {
        var router = WheelRouter()
        _ = router.press(.four, at: layout.center, layout: layout, wheel: back)
        _ = router.preparePresentation { _ in true }
        router.updateScale(0.7)
        router.move(to: top)
        #expect(router.presentation?.selected == nil)
        let released = router.release(.four, at: top)
        #expect(released == .init(consumed: true, action: nil))
    }

    @Test func selectionFollowsTheVisibleWheelEvenWhenThePointerStopsMoving() {
        var router = WheelRouter()
        let point = CGPoint(x: 600, y: 235)
        _ = router.press(.four, at: layout.center, layout: layout, wheel: back)
        _ = router.preparePresentation { _ in true }
        router.move(to: point)
        #expect(router.presentation?.selected == nil)
        router.updateScale(1.1)
        #expect(router.presentation?.selected == .up)
        let released = router.release(.four, at: point)
        #expect(released == .init(consumed: true, action: .init(preset: .back)))
    }

    @Test(arguments: [false, true])
    func releasingBeforeTheFirstVisibleFrameDoesNotRunACommand(_ prepared: Bool) {
        var router = WheelRouter()
        _ = router.press(.four, at: layout.center, layout: layout, wheel: back)
        if prepared { _ = router.preparePresentation(initialScale: 0) { _ in true } }
        let released = router.release(.four, at: top)
        #expect(released == .init(consumed: true, action: nil))
    }

    @Test func centersOnceOnFirstPresentationAndUsesTheReleasePoint() {
        var router = WheelRouter()
        var centered: [CGPoint] = []
        let recenter: (CGPoint) -> Bool = { point in
            centered.append(point)
            return true
        }
        _ = router.press(.four, at: right, layout: layout, wheel: back)
        router.move(to: top)
        #expect(router.presentation?.selected == .up)

        let initial = router.preparePresentation(recenter: recenter)
        #expect(initial?.selected == nil)
        router.move(to: top)
        let hovering = router.preparePresentation(recenter: recenter)
        #expect(hovering?.selected == .up)
        let released = router.release(.four, at: top)
        #expect(released.action == Action(preset: .back))
        let dismissed = router.preparePresentation(recenter: recenter)
        #expect(dismissed == nil)
        #expect(centered == [layout.center])

        _ = router.press(.four, at: top, layout: layout, wheel: back)
        _ = router.preparePresentation(recenter: recenter)
        let cancelled = router.release(.four, at: layout.center)
        #expect(cancelled == .init(consumed: true, action: nil))
        #expect(centered == [layout.center, layout.center])
    }

    @Test func aFailedRecenterPreservesSelectionAndDoesNotRetry() {
        var router = WheelRouter()
        _ = router.press(.five, at: right, layout: layout, wheel: back)
        router.move(to: top)

        var attempts = 0
        let recenter: (CGPoint) -> Bool = { _ in
            attempts += 1
            return false
        }
        let initial = router.preparePresentation(recenter: recenter)
        let hovering = router.preparePresentation(recenter: recenter)
        #expect(initial?.selected == .up)
        #expect(hovering?.selected == .up)
        #expect(attempts == 1)
    }

    @Test func blankSlotsHubAndOutsideCancelEvenAfterAnActionWasHighlighted() {
        for point in [right, layout.center, CGPoint(x: 600, y: 249)] {
            var router = WheelRouter()
            _ = router.press(.four, at: layout.center, layout: layout, wheel: back)
            _ = router.preparePresentation { _ in true }
            router.move(to: top)
            #expect(router.presentation?.selected == .up)
            router.move(to: point)
            #expect(router.presentation?.selected == nil)
            let released = router.release(.four, at: point)
            #expect(released == .init(consumed: true, action: nil))
        }
    }

    @Test func secondEnabledButtonDoesNotReplaceTheWheelOrRunItsAction() {
        var router = WheelRouter()
        let firstPress = router.press(.four, at: layout.center, layout: layout, wheel: back)
        #expect(firstPress)
        _ = router.preparePresentation { _ in true }
        let secondPress = router.press(.five, at: top, layout: layout, wheel: paste)
        #expect(secondPress)
        let secondRelease = router.release(.five, at: top)
        #expect(secondRelease == .init(consumed: true, action: nil))
        #expect(router.presentation?.wheelID == back.id)
        let firstRelease = router.release(.four, at: top)
        #expect(firstRelease.action == Action(preset: .back))
        _ = router.press(.five, at: layout.center, layout: layout, wheel: paste)
        _ = router.preparePresentation { _ in true }
        let nextRelease = router.release(.five, at: top)
        #expect(nextRelease.action == Action(preset: .paste))
    }

    @Test func pausedOrUnconfiguredButtonsPassThroughAndCancellationFinishesTheHeldPair() {
        var router = WheelRouter()
        let offScreenPress = router.press(.four, at: layout.center, layout: nil, wheel: back)
        #expect(!offScreenPress)
        let passThroughPress = router.press(.four, at: layout.center, layout: layout, wheel: nil)
        #expect(!passThroughPress)
        let passThroughRelease = router.release(.four, at: top)
        #expect(passThroughRelease == .init(consumed: false, action: nil))
        _ = router.press(.four, at: layout.center, layout: layout, wheel: back)
        router.move(to: top)
        router.cancel()
        #expect(router.presentation == nil)
        #expect(router.isCaptured(.four))
        let cancelledRelease = router.release(.four, at: top)
        #expect(cancelledRelease == .init(consumed: true, action: nil))
        #expect(!router.isCaptured(.four))
    }

    @Test func reconciliationClearsMissedReleasesAfterTapRecovery() {
        var router = WheelRouter()
        _ = router.press(.four, at: layout.center, layout: layout, wheel: back)
        _ = router.press(.five, at: layout.center, layout: layout, wheel: paste)
        router.cancel()
        router.reconcileHeldButtons([.five])
        #expect(!router.isCaptured(.four))
        #expect(router.isCaptured(.five))
        _ = router.press(.four, at: layout.center, layout: layout, wheel: back)
        _ = router.preparePresentation { _ in true }
        let newRelease = router.release(.four, at: top)
        #expect(newRelease.action == Action(preset: .back))
        let secondRelease = router.release(.five, at: top)
        #expect(secondRelease == .init(consumed: true, action: nil))
    }
}
