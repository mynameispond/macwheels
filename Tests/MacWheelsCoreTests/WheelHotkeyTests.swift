import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem
import Testing
@testable import MacWheelsCore

struct WheelHotkeyTests {
    private let origin = CGPoint(x: 600, y: 450)
    private let target = CGPoint(x: 750, y: 450)
    private let flags: CGEventFlags = [.maskCommand, .maskAlternate]
    private let actions: [WheelSlot: Action] = [.right: .init(preset: .forward)]
    private var layout: WheelLayout { WheelLayout(center: origin, radius: 200) }

    private var hotkey: WheelHotkey {
        WheelHotkey(recording: .init(kind: .key, code: UInt16(kVK_ANSI_Z), flags: flags.rawValue, label: "Z"))!
    }

    private func makeWheel() -> Wheel {
        Wheel(name: "Independent wheel", keyboardShortcut: hotkey, actions: actions)
    }

    @Test func releasingCommandOrOptionSelectsOnceAndConsumesTheRemainingKeyUp() {
        for stillHeld in [CGEventFlags.maskCommand, .maskAlternate] {
            var router = WheelRouter()
            let wheel = makeWheel()
            let pressed = router.press(wheel, at: origin, layout: layout, activationFlags: flags.rawValue)
            #expect(pressed)
            _ = router.preparePresentation { _ in true }
            let action = router.flagsChanged(stillHeld.rawValue, at: target)
            #expect(action == .init(preset: .forward))
            #expect(router.presentation == nil)
            #expect(router.isKeyCaptured(hotkey.keyCode))
            let remaining = router.releaseKey(hotkey.keyCode, at: target)
            #expect(remaining == .init(consumed: true, action: nil))
        }
    }

    @Test func releasingTheOriginalCommandKeyWorksEvenIfTheOtherCommandKeyIsDown() {
        let left = UInt64(NX_DEVICELCMDKEYMASK)
        let right = UInt64(NX_DEVICERCMDKEYMASK)
        var router = WheelRouter()
        let wheel = makeWheel()
        _ = router.press(wheel, at: origin, layout: layout, activationFlags: flags.rawValue | left)
        _ = router.preparePresentation { _ in true }
        let extraCommand = router.flagsChanged(flags.rawValue | left | right, at: target)
        #expect(extraCommand == nil)
        let buttonUp = router.flagsChanged(flags.rawValue | right, at: target)
        #expect(buttonUp == .init(preset: .forward))
    }

    @Test func releasingTheMainKeyFirstResolvesTheActualPointerLocation() {
        var router = WheelRouter()
        let wheel = makeWheel()
        _ = router.press(wheel, at: origin, layout: layout, activationFlags: flags.rawValue)
        _ = router.preparePresentation { _ in true }
        router.move(to: target)
        let unrelatedModifier = router.flagsChanged(flags.union(.maskShift).rawValue, at: origin)
        #expect(unrelatedModifier == nil)
        #expect(router.presentation?.wheelID == wheel.id)
        let release = router.releaseKey(hotkey.keyCode, at: origin)
        #expect(release == .init(consumed: true, action: nil))
        #expect(router.presentation == nil)
    }

    @Test func mouseAndKeyboardForTheSameWheelDoNotReleaseEachOthersSession() {
        var router = WheelRouter()
        let wheel = makeWheel()
        _ = router.press(.four, at: origin, layout: layout, wheel: wheel)
        _ = router.preparePresentation { _ in true }
        _ = router.press(wheel, at: origin, layout: layout, activationFlags: flags.rawValue)
        let keyUp = router.releaseKey(hotkey.keyCode, at: target)
        #expect(keyUp == .init(consumed: true, action: nil))
        #expect(router.presentation?.wheelID == wheel.id)
        let mouseUp = router.release(.four, at: target)
        #expect(mouseUp.action == .init(preset: .forward))

        _ = router.press(wheel, at: origin, layout: layout, activationFlags: flags.rawValue)
        _ = router.preparePresentation { _ in true }
        _ = router.press(.four, at: origin, layout: layout, wheel: wheel)
        let secondMouseUp = router.release(.four, at: target)
        #expect(secondMouseUp == .init(consumed: true, action: nil))
        let secondKeyUp = router.releaseKey(hotkey.keyCode, at: target)
        #expect(secondKeyUp.action == .init(preset: .forward))
    }

    @Test func matchesExactModifiersAndRejectsDuplicateTriggersAcrossWheels() throws {
        #expect(hotkey.matches(keyCode: UInt16(kVK_ANSI_Z), flags: flags.union(.maskAlphaShift).rawValue))
        #expect(!hotkey.matches(keyCode: UInt16(kVK_ANSI_Z), flags: flags.union(.maskShift).rawValue))
        #expect(!hotkey.matches(keyCode: UInt16(kVK_ANSI_X), flags: flags.rawValue))

        var settings = Settings()
        settings.wheels[0].keyboardShortcut = hotkey
        settings.wheels[1].keyboardShortcut = WheelHotkey(
            recording: .init(kind: .key, code: hotkey.keyCode, flags: flags.rawValue, label: "Different layout")
        )
        #expect(throws: (any Error).self) { try settings.validate() }
    }

    @Test(arguments: [kVK_F19, kVK_LeftArrow, kVK_ForwardDelete])
    func specialKeyDoesNotRequireHoldingFn(_ code: Int) {
        let recording = RecordedKey(
            kind: .key, code: UInt16(code), flags: CGEventFlags.maskSecondaryFn.rawValue, label: "Special key"
        )
        let trigger = WheelHotkey(recording: recording)
        #expect(trigger?.label == "Special key")
        #expect(trigger?.matches(keyCode: UInt16(code), flags: 0) == true)
    }

    @Test func fnWithATypingKeySurvivesSaveAndDoesNotMatchTheBareKey() throws {
        let key = UInt16(kVK_ANSI_A)
        let fn = CGEventFlags.maskSecondaryFn.rawValue
        var settings = Settings()
        settings.wheels[0].keyboardShortcut = WheelHotkey(
            recording: .init(kind: .key, code: key, flags: fn, label: "A")
        )
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        try restored.validate()

        #expect(restored.wheels[0].keyboardShortcut?.label == "Fn+A")
        #expect(restored.keyboardWheels()[.init(keyCode: key, flags: fn)]?.id == settings.wheels[0].id)
        #expect(restored.keyboardWheels()[.init(keyCode: key, flags: 0)] == nil)
    }

    @Test func releasingFnFinishesTheWheelAndConsumesTheRemainingKeyUp() throws {
        let key = UInt16(kVK_ANSI_Z)
        let ctrl = CGEventFlags.maskControl.rawValue
        let flags = ctrl | CGEventFlags.maskSecondaryFn.rawValue
        let hotkey = try #require(WheelHotkey(recording: .init(kind: .key, code: key, flags: flags, label: "Z")))
        #expect(!hotkey.matches(keyCode: key, flags: ctrl))

        let wheel = Wheel(name: "Fn wheel", keyboardShortcut: hotkey, actions: actions)
        var router = WheelRouter()
        _ = router.press(wheel, at: origin, layout: layout, activationFlags: flags)
        _ = router.preparePresentation { _ in true }
        let action = router.flagsChanged(ctrl, at: target)
        #expect(action == .init(preset: .forward))
        let release = router.releaseKey(key, at: target)
        #expect(release == .init(consumed: true, action: nil))
    }

    @Test func customPresentationRoundTripsAndLegacyFieldsMayBeMissing() throws {
        let action = Action(preset: .custom, shortcut: "Cmd+K", customName: "Quick note", customIcon: "👩‍💻")
        var settings = Settings()
        settings.wheels[0][.right] = action
        settings.wheels[0].keyboardShortcut = hotkey
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        #expect(restored == settings)
        #expect(restored.wheels[0][.right].wheelLabel == "Quick note")
        #expect(restored.wheels[0][.right].customIcon == "👩‍💻")
        try restored.validate()

        let oldAction = try JSONDecoder().decode(Action.self, from: Data(#"{"preset":"custom","shortcut":"Cmd+K"}"#.utf8))
        #expect(oldAction.wheelLabel == "Custom shortcut")
        #expect(oldAction.customIcon == nil)
    }
}
