import CoreGraphics

public struct WheelRouter {
    public struct Presentation: Equatable {
        public let wheelID: Wheel.ID
        public let layout: WheelLayout
        public let actions: [WheelSlot: Action]
        public fileprivate(set) var selected: WheelSlot?
    }

    public struct Release: Equatable {
        public let consumed: Bool
        public let action: Action?
    }

    private enum Trigger: Hashable {
        case mouse(SideButton), keyboard(CGKeyCode)
    }

    private struct Session {
        var presentation: Presentation
        var origin: CGPoint
        var pointer: CGPoint
        let trigger: Trigger
        let heldModifiers: UInt64?
        var hasPresented = false
        var pointerMoved = false
        var scale: CGFloat = 1
    }

    private var session: Session?
    private var captured: Set<Trigger> = []
    private var pendingMouseActions: [SideButton: Action] = [:]

    public init() {}

    public var presentation: Presentation? { session?.presentation }
    public var needsPresentation: Bool { session?.hasPresented == false }
    public var hasKeyboardSession: Bool { keyboardActivation != nil }
    package var keyboardActivation: (key: CGKeyCode, flags: UInt64)? {
        guard let session, case .keyboard(let key) = session.trigger, let flags = session.heldModifiers else { return nil }
        return (key, flags)
    }
    public var isInteracting: Bool { session != nil || !pendingMouseActions.isEmpty }

    public mutating func preparePresentation(initialScale: CGFloat = 1, recenter: (CGPoint) -> Bool) -> Presentation? {
        guard var session else { return nil }
        if session.hasPresented { return session.presentation }
        session.hasPresented = true
        let center = session.presentation.layout.center
        if recenter(center) {
            session.origin = center
            session.pointer = center
            session.pointerMoved = false
            session.presentation.selected = nil
        }
        self.session = session
        updateScale(initialScale)
        return presentation
    }

    public mutating func updateScale(_ scale: CGFloat) {
        guard let session, session.hasPresented, session.scale != scale else { return }
        self.session?.scale = scale
        move(to: session.pointer)
    }

    public mutating func press(
        _ button: SideButton, at point: CGPoint, layout: WheelLayout?, wheel: Wheel?
    ) -> Bool {
        begin(.mouse(button), wheel: wheel, at: point, layout: layout, heldModifiers: nil)
    }

    public mutating func press(_ button: SideButton, action: Action) -> Bool {
        if isCaptured(button) { return true }
        guard action.preset != .none else { return false }
        captured.insert(.mouse(button))
        pendingMouseActions[button] = action
        return true
    }

    public mutating func press(
        _ wheel: Wheel, at point: CGPoint, layout: WheelLayout?, activationFlags: UInt64
    ) -> Bool {
        guard let hotkey = wheel.keyboardShortcut else { return false }
        return begin(
            .keyboard(hotkey.keyCode), wheel: wheel, at: point, layout: layout,
            heldModifiers: hotkey.heldModifierFlags(atActivation: activationFlags)
        )
    }

    private mutating func begin(
        _ trigger: Trigger, wheel: Wheel?, at point: CGPoint, layout: WheelLayout?, heldModifiers: UInt64?
    ) -> Bool {
        if captured.contains(trigger) { return true }
        guard let wheel, let layout else { return false }
        captured.insert(trigger)
        if session == nil {
            session = Session(
                presentation: Presentation(wheelID: wheel.id, layout: layout, actions: wheel.actions, selected: nil),
                origin: point, pointer: point, trigger: trigger, heldModifiers: heldModifiers
            )
        }
        return true
    }

    public mutating func move(to point: CGPoint) {
        guard var session else { return }
        session.pointer = point
        let dx = point.x - session.origin.x
        let dy = point.y - session.origin.y
        session.pointerMoved = session.pointerMoved || dx * dx + dy * dy >= 9
        if session.pointerMoved,
           let slot = session.presentation.layout.slot(at: point, scale: session.scale),
           let action = session.presentation.actions[slot], action.preset != .none {
            session.presentation.selected = slot
        } else {
            session.presentation.selected = nil
        }
        self.session = session
    }

    public mutating func release(_ button: SideButton, at point: CGPoint) -> Release {
        if let action = pendingMouseActions.removeValue(forKey: button) {
            captured.remove(.mouse(button))
            return Release(consumed: true, action: action)
        }
        return release(.mouse(button), at: point)
    }

    public mutating func releaseKey(_ key: CGKeyCode, at point: CGPoint) -> Release {
        release(.keyboard(key), at: point)
    }

    public mutating func flagsChanged(_ flags: UInt64, at point: CGPoint) -> Action? {
        guard let session, let heldModifiers = session.heldModifiers,
              flags & heldModifiers != heldModifiers else { return nil }
        // Keep the main key captured until its key-up even when a modifier finishes the wheel.
        return finish(session.trigger, at: point)
    }

    private mutating func release(_ trigger: Trigger, at point: CGPoint) -> Release {
        guard captured.remove(trigger) != nil else { return Release(consumed: false, action: nil) }
        return Release(consumed: true, action: finish(trigger, at: point))
    }

    private mutating func finish(_ trigger: Trigger, at point: CGPoint) -> Action? {
        guard let session, session.trigger == trigger else { return nil }
        defer { self.session = nil }
        guard session.hasPresented else { return nil }
        move(to: point)
        guard let presentation, let selected = presentation.selected else { return nil }
        return presentation.actions[selected]
    }

    public func isCaptured(_ button: SideButton) -> Bool {
        captured.contains(.mouse(button))
    }

    public func isKeyCaptured(_ key: CGKeyCode) -> Bool {
        captured.contains(.keyboard(key))
    }

    public mutating func cancel() {
        session = nil
        pendingMouseActions.removeAll()
    }

    package mutating func cancelKeyboardSession() {
        if hasKeyboardSession { session = nil }
    }

    public mutating func reconcileHeldButtons(_ held: Set<SideButton>) {
        pendingMouseActions = pendingMouseActions.filter { held.contains($0.key) }
        captured = captured.filter {
            if case .mouse(let button) = $0 { return held.contains(button) }
            return true
        }
    }

    public mutating func reconcileHeldKeys(_ isHeld: (CGKeyCode) -> Bool) {
        captured = captured.filter {
            if case .keyboard(let key) = $0 { return isHeld(key) }
            return true
        }
    }
}
