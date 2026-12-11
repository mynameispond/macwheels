import AppKit
import MacWheelsCore
import QuartzCore
import Observation
import SwiftUI

@MainActor
final class WheelPanel: NSPanel {
    private let model = WheelPanelModel()
    private let pointer = WheelPointer()
    private let selectionScaleDidChange: (CGFloat) -> Void
    private var motion: WheelMotion?
    private var displayLink: CADisplayLink?
    private var motionFrame: WheelMotion.Frame = .collapsed

    init(selectionScaleDidChange: @escaping (CGFloat) -> Void) {
        self.selectionScaleDidChange = selectionScaleDidChange
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        title = "MacWheels"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isMovable = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .ignoresCycle]

        let controller = NSHostingController(rootView: WheelPanelContent(model: model))
        controller.sizingOptions = []
        contentViewController = controller
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func present(_ presentation: WheelRouter.Presentation, startsSession: Bool) {
        let wasVisible = isVisible
        if model.presentation?.layout != presentation.layout || !wasVisible {
            guard let primaryTop = NSScreen.screens.first?.frame.maxY else { return }
            let bounds = presentation.layout.appKitFrame(primaryTop: primaryTop)
            let overshootRoom = (presentation.layout.radius * 0.15).rounded(.up)
            setFrame(bounds.insetBy(dx: -overshootRoom, dy: -overshootRoom), display: false)
        }
        model.presentation = presentation

        if startsSession || !wasVisible || motion?.opening == false {
            beginMotion(opening: true, from: wasVisible ? motionFrame : .collapsed)
        }
        if presentation.selected != nil {
            pointer.show()
        } else {
            pointer.hide()
        }
    }

    func clearPointer() {
        pointer.hide()
    }

    func dismiss() {
        clearPointer()
        guard isVisible, motion?.opening != false else { return }
        beginMotion(opening: false, from: motionFrame)
    }

    private func beginMotion(opening: Bool, from frame: WheelMotion.Frame) {
        let now = CACurrentMediaTime()
        let animation = WheelMotion(
            opening: opening, from: frame, start: now,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        motion = animation
        apply(animation.frame(at: now))
        if opening {
            orderFrontRegardless()
        }
        if displayLink == nil {
            let link = self.displayLink(target: self, selector: #selector(advanceMotion))
            displayLink = link
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func advanceMotion() {
        guard let motion else { return }
        let now = CACurrentMediaTime()
        let frame = motion.frame(at: now)
        apply(frame)
        if motion.opening {
            // A new wheel receives its selection scale on its own display tick.
            selectionScaleDidChange(frame.opacity > 0 ? frame.scale : 0)
        }
        guard motion.isFinished(at: now) else { return }
        displayLink?.invalidate()
        displayLink = nil
        self.motion = nil
        if !motion.opening {
            orderOut(nil)
            model.presentation = nil
        }
    }

    private func apply(_ frame: WheelMotion.Frame) {
        motionFrame = frame
        model.scale = frame.scale
        alphaValue = frame.opacity
    }
}

@MainActor
@Observable
private final class WheelPanelModel {
    var presentation: WheelRouter.Presentation?
    var scale: CGFloat = 0.5
}

private struct WheelPanelContent: View {
    let model: WheelPanelModel

    var body: some View {
        Group {
            if let presentation = model.presentation {
                WheelView(presentation: presentation).scaleEffect(model.scale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}
