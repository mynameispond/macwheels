import AppKit
import Carbon.HIToolbox
import CoreGraphics
import MacWheelsCore

@MainActor
final class MouseMonitor {
    enum Status: Equatable {
        case active, paused, permissions, unavailable
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var router = WheelRouter()
    private var panel: WheelPanel?
    private var renderQueued = false
    private var actionGeneration = 0
    private var settings: Settings?
    private var keyboardWheels: [WheelHotkey.Signature: Wheel] = [:]
    private var paused = false
    private var isShowingOpenError = false
    private var isHandlingDialogInput: Bool { isShowingOpenError || KeyboardCapture.isRecording }
    private var isEditingText: Bool {
        NSApp.isActive && (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable == true
    }

    private func isWindowCommand(_ key: CGKeyCode, flags: UInt64) -> Bool {
        guard NSApp.isActive, NSApp.keyWindow != nil else { return false }
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
        let pressedModifiers = CGEventFlags(rawValue: flags).intersection(modifiers)
        if Int(key) == kVK_Tab {
            return pressedModifiers.isEmpty || pressedModifiers == .maskShift
        }
        return pressedModifiers.isEmpty && [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Escape, kVK_Space].contains(Int(key))
    }

    private(set) var canListen = false
    private(set) var canPost = false

    func update(settings: Settings?, paused: Bool) {
        guard self.settings != settings || self.paused != paused else { return }
        self.settings = settings
        keyboardWheels = settings?.keyboardWheels() ?? [:]
        self.paused = paused
        cancelWheel()
    }

    func refresh() -> Status {
        canListen = CGPreflightListenEventAccess()
        canPost = CGPreflightPostEventAccess()
        guard canListen, canPost else {
            stop()
            return .permissions
        }
        if let tap, !CFMachPortIsValid(tap) {
            stop()
        }
        if paused || settings == nil {
            return .paused
        }

        if tap == nil {
            start()
        }
        guard let tap else { return .unavailable }
        if !CGEvent.tapIsEnabled(tap: tap) {
            recoverWheel()
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return CGEvent.tapIsEnabled(tap: tap) ? .active : .unavailable
    }

    func cancelWheel() {
        actionGeneration &+= 1
        router.cancel()
        panel?.clearPointer()
        scheduleRender()
    }

    func cancelKeyboardWheelForWindowInput() {
        guard let activation = router.keyboardActivation,
              isEditingText || isWindowCommand(activation.key, flags: activation.flags) else { return }
        router.cancelKeyboardSession()
        panel?.clearPointer()
        scheduleRender()
    }

    func recoverWheel() {
        cancelWheel()
        let held = SideButton.allCases.filter { button in
            guard let mouseButton = CGMouseButton(rawValue: UInt32(button.rawValue)) else { return false }
            return CGEventSource.buttonState(.hidSystemState, button: mouseButton)
        }
        router.reconcileHeldButtons(Set(held))
        router.reconcileHeldKeys { CGEventSource.keyState(.hidSystemState, key: $0) }
    }

    func stop() {
        guard let tap else { return }
        cancelWheel()
        router = WheelRouter()
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.source = nil
        self.tap = nil
    }

    private func start() {
        let types: [CGEventType] = [
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .leftMouseDragged, .rightMouseDragged,
            .keyDown, .keyUp, .flagsChanged
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                // The source runs exclusively on the main run loop.
                nonisolated(unsafe) let event = event
                let consumed = MainActor.assumeIsolated {
                    Unmanaged<MouseMonitor>.fromOpaque(context).takeUnretainedValue().consumes(type, event)
                }
                return consumed ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            return
        }

        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func consumes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if router.isInteracting, isHandlingDialogInput {
            cancelWheel()
        } else {
            cancelKeyboardWheelForWindowInput()
        }

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            cancelWheel()
            return false
        case .keyDown, .keyUp, .flagsChanged:
            return consumesKeyboard(type, event)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let previous = router.presentation?.selected
            router.move(to: event.location)
            if previous != router.presentation?.selected || router.presentation?.selected != nil {
                scheduleRender()
            }
        default:
            break
        }

        guard type == .otherMouseDown || type == .otherMouseUp || type == .otherMouseDragged,
              let button = SideButton(rawValue: event.getIntegerValueField(.mouseEventButtonNumber)) else {
            return false
        }

        switch type {
        case .otherMouseDown:
            guard !paused, let settings, !isHandlingDialogInput,
                  CGPreflightListenEventAccess(), CGPreflightPostEventAccess() else {
                return router.isCaptured(button)
            }
            switch settings.binding(for: button) {
            case .passThrough:
                return router.isCaptured(button)
            case .runAction(let action):
                return router.press(button, action: action)
            case .openWheel:
                let consumed = router.press(
                    button, at: event.location, layout: layout(at: event.location), wheel: settings.wheel(for: button)
                )
                if consumed { scheduleRender() }
                return consumed
            }
        case .otherMouseUp:
            let result = router.release(button, at: event.location)
            return handleRelease(result, at: event.location)
        case .otherMouseDragged where router.isCaptured(button):
            // Preserve live pointer movement without delivering a drag for a captured button.
            event.type = .mouseMoved
            event.setIntegerValueField(.mouseEventButtonNumber, value: 0)
            return false
        default:
            return false
        }
    }

    private func consumesKeyboard(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUserData) != ActionPerformer.keyboardEventTag else {
            return false
        }
        let key = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.rawValue
        switch type {
        case .keyUp:
            guard router.isKeyCaptured(key) else { return false }
            let point = CGEvent(source: nil)?.location ?? event.location
            let result = router.releaseKey(key, at: point)
            return handleRelease(result, at: point)
        case .flagsChanged:
            guard router.hasKeyboardSession else { return false }
            let point = CGEvent(source: nil)?.location ?? event.location
            let action = router.flagsChanged(flags, at: point)
            if router.presentation == nil { scheduleRender() }
            if let action { enqueue(action, at: point) }
            return false
        case .keyDown:
            if router.isKeyCaptured(key) { return true }
            let signature = WheelHotkey.Signature(keyCode: key, flags: flags)
            guard !paused, let wheel = keyboardWheels[signature],
                  event.getIntegerValueField(.keyboardEventAutorepeat) == 0, !isHandlingDialogInput, !isEditingText,
                  !isWindowCommand(key, flags: flags),
                  CGPreflightListenEventAccess(), CGPreflightPostEventAccess(),
                  let point = CGEvent(source: nil)?.location else { return false }
            let consumed = router.press(wheel, at: point, layout: layout(at: point), activationFlags: flags)
            if consumed { scheduleRender() }
            return consumed
        default:
            return false
        }
    }

    private func handleRelease(_ result: WheelRouter.Release, at point: CGPoint) -> Bool {
        if result.consumed { scheduleRender() }
        if let action = result.action { enqueue(action, at: point) }
        return result.consumed
    }

    private func layout(at point: CGPoint) -> WheelLayout? {
        let screens = NSScreen.screens
        guard let primaryTop = screens.first?.frame.maxY else { return nil }
        let displays = screens.map { WheelLayout.flipVertically($0.frame, primaryTop: primaryTop) }
        return WheelLayout.centered(at: point, on: displays)
    }

    private func scheduleRender() {
        guard !renderQueued else { return }
        renderQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            renderQueued = false
            let startsSession = router.needsPresentation
            let presentation = router.preparePresentation(initialScale: 0) { CGWarpMouseCursorPosition($0) == .success }
            if let presentation {
                if panel == nil {
                    panel = WheelPanel { [weak self] scale in
                        guard let self else { return }
                        let selected = router.presentation?.selected
                        router.updateScale(scale)
                        if selected != router.presentation?.selected { scheduleRender() }
                    }
                }
                panel?.present(presentation, startsSession: startsSession)
            } else {
                panel?.dismiss()
            }
        }
    }

    private func enqueue(_ action: MacWheelsCore.Action, at location: CGPoint) {
        let generation = actionGeneration
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.actionGeneration, !isHandlingDialogInput,
                  CGPreflightListenEventAccess(), CGPreflightPostEventAccess(),
                  let target, NSWorkspace.shared.frontmostApplication?.processIdentifier == target else { return }

            do {
                let execution = try action.execution()
                ActionPerformer.run(execution, at: location, appPID: target) { [weak self] url, error in
                    let name: String
                    if url.isFileURL {
                        name = url.pathExtension.lowercased() == "app"
                            ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
                    } else {
                        name = url.host ?? "website"
                    }
                    self?.showOpenError(for: name, error: error)
                }
            } catch {
                if action.preset == .openWebsite { showOpenError(for: "website", error: error) }
            }
        }
    }

    private func showOpenError(for name: String, error: any Error) {
        guard !isShowingOpenError else { return }
        isShowingOpenError = true
        defer { isShowingOpenError = false }

        cancelWheel()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn’t open \(name)"
        alert.informativeText = "\(error.localizedDescription)\n\nCheck the target in Settings and try again."
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.runModal()
    }
}
