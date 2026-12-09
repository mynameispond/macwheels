import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem
import Testing
@testable import MacWheelsCore

struct KeyRecordingTests {
    private let command = CGEventFlags.maskCommand.rawValue
    private let shift = CGEventFlags.maskShift.rawValue

    @Test func standaloneRightCommandIsAKeyInTheSequence() {
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(CGKeyCode(kVK_RightCommand), pressed: true, flags: command)
        recorder.changeModifier(CGKeyCode(kVK_RightCommand), pressed: false, flags: 0)
        #expect(recorder.keys == [
            RecordedKey(kind: .modifier, code: CGKeyCode(kVK_RightCommand), flags: 0, label: "Right ⌘")
        ])
    }

    @Test func commandInAChordIsNotAnExtraStepAndRepeatsAreIgnored() {
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(CGKeyCode(kVK_Command), pressed: true, flags: command)
        recorder.recordKey(CGKeyCode(kVK_ANSI_K), flags: command, label: "K", isRepeat: false)
        recorder.recordKey(CGKeyCode(kVK_ANSI_K), flags: command, label: "K", isRepeat: true)
        recorder.recordKey(CGKeyCode(kVK_ANSI_C), flags: command | shift, label: "C", isRepeat: false)
        recorder.changeModifier(CGKeyCode(kVK_Command), pressed: false, flags: 0)
        #expect(recorder.keys == [
            RecordedKey(kind: .key, code: CGKeyCode(kVK_ANSI_K), flags: command, label: "K"),
            RecordedKey(kind: .key, code: CGKeyCode(kVK_ANSI_C), flags: command | shift, label: "C")
        ])
    }

    @Test func overlappingModifierKeysKeepTheirExactOrderInOneStep() {
        let leftCommand = UInt16(kVK_Command)
        let rightShift = UInt16(kVK_RightShift)
        let commandDown = command | UInt64(NX_DEVICELCMDKEYMASK)
        let bothDown = commandDown | shift | UInt64(NX_DEVICERSHIFTKEYMASK)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(leftCommand, pressed: true, flags: commandDown)
        recorder.changeModifier(rightShift, pressed: true, flags: bothDown)
        recorder.changeModifier(rightShift, pressed: false, flags: commandDown)
        recorder.changeModifier(leftCommand, pressed: false, flags: 0)
        #expect(recorder.keys.count == 1)
        #expect(recorder.keys.first?.kind == .modifierChord)
        #expect(recorder.keys.first?.modifierChanges == [
            .init(code: leftCommand, pressed: true, flags: commandDown),
            .init(code: rightShift, pressed: true, flags: bothDown),
            .init(code: rightShift, pressed: false, flags: commandDown),
            .init(code: leftCommand, pressed: false, flags: 0)
        ])
    }

    @Test func recordsFunctionKeypadAndMediaCodesWithoutTheLegacyTextParser() {
        var recorder = KeySequenceRecorder()
        recorder.recordKey(CGKeyCode(kVK_F19), flags: 0, label: "F19", isRepeat: false)
        recorder.recordKey(CGKeyCode(kVK_ANSI_Keypad9), flags: 0, label: "Keypad 9", isRepeat: false)
        recorder.recordMedia(UInt16(NX_KEYTYPE_PLAY), flags: 0, label: "Play / Pause")
        #expect(recorder.keys.map(\.kind) == [.key, .key, .media])
        #expect(recorder.keys.map(\.code) == [UInt16(kVK_F19), UInt16(kVK_ANSI_Keypad9), UInt16(NX_KEYTYPE_PLAY)])
    }

    @Test func incompleteModifierIsDiscardedWhenFocusIsLost() {
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(CGKeyCode(kVK_Command), pressed: true, flags: command)
        recorder.cancelPendingModifiers()
        recorder.changeModifier(CGKeyCode(kVK_Command), pressed: false, flags: 0)
        #expect(recorder.keys.isEmpty)
    }

    @Test func recordedSequenceRoundTripsAndLegacySettingsStillDecode() throws {
        var settings = Settings()
        let keys = [RecordedKey(kind: .key, code: CGKeyCode(kVK_ANSI_K), flags: command, label: "K")]
        settings.wheels[0][.up] = Action(preset: .custom, recordedKeys: keys)
        let data = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(Settings.self, from: data)
        #expect(restored == settings)
        #expect(try restored.wheels[0][.up].execution() == .recordedKeys(keys))

        let legacy = Data(#"{"preset":"custom","shortcut":"Cmd+K"}"#.utf8)
        let action = try JSONDecoder().decode(Action.self, from: legacy)
        #expect(action.recordedKeys == nil)
        #expect(try action.execution() == .shortcuts([Shortcut(kVK_ANSI_K, .command)]))
    }

    @Test func rejectsMalformedRecordedKeysAndKeepsTheExistingLimit() throws {
        let unknownModifier = RecordedKey(kind: .modifier, code: CGKeyCode(kVK_ANSI_A), flags: 0, label: "A")
        let invalid = Action(preset: .custom, recordedKeys: [unknownModifier])
        #expect(throws: (any Error).self) { try invalid.execution() }

        var recorder = KeySequenceRecorder()
        for _ in 0..<30 {
            recorder.recordKey(CGKeyCode(kVK_ANSI_A), flags: 0, label: "A", isRepeat: false)
        }
        #expect(recorder.keys.count == 16)
        let oversized = Action(preset: .custom, recordedKeys: recorder.keys + [recorder.keys[0]])
        #expect(throws: (any Error).self) { try oversized.execution() }
    }
}
