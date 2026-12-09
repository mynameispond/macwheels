import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.hidsystem
import MacWheelsCore

@MainActor
enum ActionPerformer {
    static let keyboardEventTag: Int64 = 0x4d57_5748_4b45_5953

    static func run(_ execution: Action.Execution, at location: CGPoint, appPID: pid_t) {
        switch execution {
        case .missionControl: openOverview(arguments: [])
        case .appWindows: openOverview(arguments: ["2"])
        case .showDesktop: openOverview(arguments: ["1"])
        case .closeWindow: closeWindow(of: appPID)
        case .shortcuts(let shortcuts): postShortcuts(shortcuts)
        case .recordedKeys(let keys): postRecordedKeys(keys)
        case .mediaKey(let code): postMediaKey(code)
        case let .click(button, count):
            postClick(button, count: count, at: CGEvent(source: nil)?.location ?? location)
        case let .scroll(vertical, horizontal):
            CGEvent(
                scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                wheel1: vertical, wheel2: horizontal, wheel3: 0
            )?.post(tap: .cgSessionEventTap)
        case .open(let url):
            NSWorkspace.shared.open(url)
        case .openApplication(let url):
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private static func openOverview(arguments: [String]) {
        // macOS 27.2.1 ignores the synthetic system shortcuts for these actions.
        // The built-in launcher handles Show Desktop (1) and Application Windows (2).
        let launcher = URL(fileURLWithPath: "/System/Applications/Mission Control.app", isDirectory: true)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = true
        configuration.arguments = arguments
        NSWorkspace.shared.openApplication(at: launcher, configuration: configuration) { _, error in
            if let error {
                NSLog("MacWheels could not open Mission Control: %@", error.localizedDescription)
            }
        }
    }

    private static func closeWindow(of pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        guard let window = element(kAXFocusedWindowAttribute, of: app),
              let button = element(kAXCloseButtonAttribute, of: window) else { return }
        AXUIElementPerformAction(button, kAXPressAction as CFString)
    }

    private static func element(_ attribute: String, of parent: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func postShortcuts(_ shortcuts: [Shortcut]) {
        let source = CGEventSource(stateID: .privateState)
        for shortcut in shortcuts {
            let flags = CGEventFlags(rawValue: shortcut.modifiers.rawValue)
            postKey(shortcut.keyCode, source: source, downFlags: flags, upFlags: flags)
        }
    }

    private static func postRecordedKeys(_ keys: [RecordedKey]) {
        let source = CGEventSource(stateID: .privateState)
        for key in keys {
            let flags = CGEventFlags(rawValue: key.flags)
            switch key.kind {
            case .key:
                postKey(key.code, source: source, downFlags: flags, upFlags: flags)
            case .modifier:
                guard let modifier = KeyModifier(key.code) else { continue }
                let downFlags = modifier.mask.union(CGEventFlags(rawValue: modifier.sidedMask)).union(flags)
                if modifier.mask == .maskAlphaShift {
                    let current = CGEventSource.flagsState(.combinedSessionState)
                    let capsFlags = current.contains(.maskAlphaShift) ? flags : downFlags
                    postModifier(key.code, source: source, flags: capsFlags)
                } else {
                    postModifier(key.code, source: source, flags: downFlags)
                    postModifier(key.code, source: source, flags: flags)
                }
            case .modifierChord:
                for change in key.modifierChanges ?? [] {
                    postModifier(change.code, source: source, flags: CGEventFlags(rawValue: change.flags))
                }
            case .media:
                postMediaKey(Int(key.code), modifiers: key.flags)
            }
        }
    }

    private static func postKey(
        _ code: CGKeyCode, source: CGEventSource?, downFlags: CGEventFlags, upFlags: CGEventFlags
    ) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return }
        down.flags = downFlags
        up.flags = upFlags
        down.setIntegerValueField(.eventSourceUserData, value: keyboardEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: keyboardEventTag)
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }

    private static func postModifier(_ code: CGKeyCode, source: CGEventSource?, flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true) else { return }
        event.type = .flagsChanged
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: keyboardEventTag)
        event.post(tap: .cgSessionEventTap)
    }

    private static func postMediaKey(_ code: Int, modifiers: UInt64 = 0) {
        // The auxiliary-key payload carries the key code and the down/up state.
        for state in [0x0A, 0x0B] {
            let flags = state << 8
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(flags) | UInt(modifiers)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                data1: (code << 16) | flags, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private static func postClick(_ button: CGMouseButton, count: Int, at location: CGPoint) {
        guard !CGEventSource.buttonState(.hidSystemState, button: button) else { return }
        let types: (CGEventType, CGEventType)
        switch button {
        case .left: types = (.leftMouseDown, .leftMouseUp)
        case .right: types = (.rightMouseDown, .rightMouseUp)
        default: types = (.otherMouseDown, .otherMouseUp)
        }
        for click in 1...count {
            guard let down = CGEvent(mouseEventSource: nil, mouseType: types.0, mouseCursorPosition: location, mouseButton: button),
                  let up = CGEvent(mouseEventSource: nil, mouseType: types.1, mouseCursorPosition: location, mouseButton: button) else {
                return
            }
            down.setIntegerValueField(.mouseEventClickState, value: Int64(click))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(click))
            up.setIntegerValueField(.mouseEventNumber, value: down.getIntegerValueField(.mouseEventNumber))
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        }
    }
}
