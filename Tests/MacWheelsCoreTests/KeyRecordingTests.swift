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

    @Test(arguments: [false, true])
    func capsLockStaysBetweenTheHeldModifiersPressAndRelease(_ togglesTwice: Bool) throws {
        let leftCommand = UInt16(kVK_Command)
        let capsLock = UInt16(kVK_CapsLock)
        let commandDown = command | UInt64(NX_DEVICELCMDKEYMASK)
        let caps = CGEventFlags.maskAlphaShift.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(leftCommand, pressed: true, flags: commandDown)
        recorder.changeModifier(capsLock, pressed: true, flags: commandDown | caps)
        if togglesTwice { recorder.changeModifier(capsLock, pressed: false, flags: commandDown) }
        let releaseFlags = togglesTwice ? 0 : caps
        recorder.changeModifier(leftCommand, pressed: false, flags: releaseFlags)

        #expect(recorder.keys.count == 1)
        let key = try #require(recorder.keys.first)
        #expect(key.kind == .modifierChord)
        var expected: [RecordedKey.ModifierChange] = [
            .init(code: leftCommand, pressed: true, flags: commandDown),
            .init(code: capsLock, pressed: true, flags: commandDown | caps)
        ]
        if togglesTwice { expected.append(.init(code: capsLock, pressed: false, flags: commandDown)) }
        expected.append(.init(code: leftCommand, pressed: false, flags: releaseFlags))
        #expect(key.modifierChanges == expected)
        let action = Action(preset: .custom, recordedKeys: recorder.keys)
        let restored = try JSONDecoder().decode(Action.self, from: JSONEncoder().encode(action))
        #expect(try restored.execution() == .recordedKeys(recorder.keys))
    }

    @Test(arguments: [false, true])
    func capsLockAndTypingKeepTheSurroundingModifierTransitionsInOrder(typeBeforeCapsLock: Bool) throws {
        let caps = CGEventFlags.maskAlphaShift.rawValue
        let leftCommand = UInt16(kVK_Command)
        let capsLock = UInt16(kVK_CapsLock)
        let j = UInt16(kVK_ANSI_J)
        let k = UInt16(kVK_ANSI_K)
        let commandDown = command | UInt64(NX_DEVICELCMDKEYMASK)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(leftCommand, pressed: true, flags: commandDown)
        if typeBeforeCapsLock {
            recorder.recordKey(j, flags: commandDown, label: "J", isRepeat: false)
        }
        recorder.changeModifier(capsLock, pressed: true, flags: commandDown | caps)
        recorder.recordKey(k, flags: commandDown | caps, label: "K", isRepeat: false)
        recorder.changeModifier(leftCommand, pressed: false, flags: caps)

        let chord = try #require(recorder.keys.first)
        #expect(recorder.keys.count == 1)
        #expect(chord.kind == .modifierChord)
        #expect(chord.modifierChanges?.map(\.code) == [leftCommand] + (typeBeforeCapsLock ? [j] : []) + [capsLock, k, leftCommand])
        #expect(chord.modifierChanges?.map(\.pressed) == Array(repeating: true, count: typeBeforeCapsLock ? 4 : 3) + [false])
        let action = Action(preset: .custom, recordedKeys: [chord])
        let encoded = try JSONEncoder().encode(action)
        #expect(try JSONDecoder().decode(Action.self, from: encoded).execution() == .recordedKeys([chord]))
    }

    @Test func aModifierTapAfterAnOrdinaryShortcutRemainsASeparateStep() {
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(UInt16(kVK_Command), pressed: true, flags: command)
        recorder.recordKey(UInt16(kVK_ANSI_K), flags: command, label: "K", isRepeat: false)
        recorder.changeModifier(UInt16(kVK_Shift), pressed: true, flags: command | shift)
        recorder.changeModifier(UInt16(kVK_Shift), pressed: false, flags: command)
        recorder.changeModifier(UInt16(kVK_Command), pressed: false, flags: 0)

        #expect(recorder.keys.map(\.kind) == [.key, .modifier])
        #expect(recorder.keys.last?.flags == command)
    }

    @Test func confirmingWithBothCommandKeysHeldFinishesTheCapsLockChord() throws {
        let left = UInt16(kVK_Command)
        let right = UInt16(kVK_RightCommand)
        let capsLock = UInt16(kVK_CapsLock)
        let leftDown = command | UInt64(NX_DEVICELCMDKEYMASK)
        let bothDown = leftDown | UInt64(NX_DEVICERCMDKEYMASK)
        let caps = CGEventFlags.maskAlphaShift.rawValue
        let j = UInt16(kVK_ANSI_J)
        let media = UInt16(NX_KEYTYPE_PLAY)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(left, pressed: true, flags: leftDown)
        recorder.recordKey(j, flags: leftDown, label: "J", isRepeat: false)
        recorder.changeModifier(right, pressed: true, flags: bothDown)
        recorder.changeModifier(capsLock, pressed: true, flags: bothDown | caps)
        recorder.recordMedia(media, flags: bothDown | caps, label: "Play / Pause")

        let preview = recorder.keys
        let finished = recorder.finish()
        #expect(finished == preview)
        #expect(finished.count == 1)
        let changes = try #require(finished.first?.modifierChanges)
        #expect(changes.map(\.code) == [left, j, right, capsLock, media, right, left])
        #expect(changes.compactMap(\.recordedInput).map(\.kind) == [.key, .media])
        #expect(Array(changes.suffix(2)) == [
            .init(code: right, pressed: false, flags: leftDown | caps),
            .init(code: left, pressed: false, flags: caps)
        ])
        #expect(try Action(preset: .custom, recordedKeys: finished).execution() == .recordedKeys(finished))
    }

    @Test func anOrdinaryHeldShortcutCanFillAllSixteenSteps() {
        let modifier = UInt16(kVK_Command)
        let key = UInt16(kVK_ANSI_K)
        let caps = CGEventFlags.maskAlphaShift.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(modifier, pressed: true, flags: command)
        for _ in 0..<RecordedKey.limit {
            recorder.recordKey(key, flags: command, label: "K", isRepeat: false)
        }
        recorder.changeModifier(UInt16(kVK_CapsLock), pressed: true, flags: command | caps)
        recorder.changeModifier(modifier, pressed: false, flags: caps)

        #expect(recorder.keys == Array(
            repeating: RecordedKey(kind: .key, code: key, flags: command, label: "K"),
            count: RecordedKey.limit
        ))
    }

    @Test func aFullCapsLockChordSurvivesTheNextModifierPress() throws {
        let cmd = UInt16(kVK_Command)
        let shiftKey = UInt16(kVK_Shift)
        let optionKey = UInt16(kVK_Option)
        let caps = CGEventFlags.maskAlphaShift.rawValue
        let option = CGEventFlags.maskAlternate.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        recorder.changeModifier(UInt16(kVK_CapsLock), pressed: true, flags: command | caps)
        recorder.recordKey(UInt16(kVK_ANSI_K), flags: command | caps, label: "K", isRepeat: false)
        for _ in 0..<14 {
            recorder.changeModifier(shiftKey, pressed: true, flags: command | shift | caps)
            recorder.changeModifier(shiftKey, pressed: false, flags: command | caps)
        }
        let firstChord = try #require(recorder.keys.first)
        #expect(firstChord.modifierChanges?.count == RecordedKey.modifierChangeLimit)

        recorder.changeModifier(optionKey, pressed: true, flags: command | option | caps)
        recorder.changeModifier(optionKey, pressed: false, flags: command | caps)
        recorder.changeModifier(cmd, pressed: false, flags: caps)

        #expect(recorder.keys.map(\.kind) == [.modifierChord, .modifierChord])
        let splitChord = try #require(recorder.keys.first?.modifierChanges)
        #expect(splitChord.dropLast().elementsEqual(firstChord.modifierChanges?.dropLast() ?? []))
        #expect(splitChord.last == .init(code: cmd, pressed: false, flags: caps, splitBoundary: true))
        #expect(recorder.keys.last?.modifierChanges?.last == .init(code: cmd, pressed: false, flags: caps))
    }

    @Test func capsLockChordStillCountsTypedKeysTowardTheSequenceLimit() throws {
        let ordinary = UInt16(kVK_ANSI_A)
        let caps = CGEventFlags.maskAlphaShift.rawValue
        var recorder = KeySequenceRecorder()
        for _ in 0..<(RecordedKey.limit - 2) {
            recorder.recordKey(ordinary, flags: 0, label: "A", isRepeat: false)
        }
        recorder.changeModifier(UInt16(kVK_Command), pressed: true, flags: command)
        recorder.changeModifier(UInt16(kVK_CapsLock), pressed: true, flags: command | caps)
        recorder.recordKey(UInt16(kVK_ANSI_K), flags: command | caps, label: "K", isRepeat: false)
        recorder.recordKey(UInt16(kVK_ANSI_L), flags: command | caps, label: "L", isRepeat: false)
        recorder.changeModifier(UInt16(kVK_Command), pressed: false, flags: caps)

        let keys = recorder.keys
        let chord = try #require(keys.last)
        #expect(chord.modifierChanges?.compactMap(\.recordedInput).map(\.label) == ["K"])
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
        let extra = RecordedKey(kind: .key, code: ordinary, flags: 0, label: "A")
        #expect(throws: (any Error).self) { try Action(preset: .custom, recordedKeys: keys + [extra]).execution() }
    }

    @Test(arguments: [false, true])
    func aFullCapsLockChordKeepsTheNextInput(toggleCapsLock: Bool) throws {
        let cmd = UInt16(kVK_Command)
        let capsLock = UInt16(kVK_CapsLock)
        let caps = CGEventFlags.maskAlphaShift.rawValue
        let k = UInt16(kVK_ANSI_K)
        let l = UInt16(kVK_ANSI_L)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        recorder.changeModifier(capsLock, pressed: true, flags: command | caps)
        for _ in 0..<14 {
            recorder.changeModifier(UInt16(kVK_Shift), pressed: true, flags: command | shift | caps)
            recorder.changeModifier(UInt16(kVK_Shift), pressed: false, flags: command | caps)
        }
        recorder.recordKey(k, flags: command | caps, label: "K", isRepeat: false)
        if toggleCapsLock {
            recorder.changeModifier(capsLock, pressed: false, flags: command)
        }
        let finalFlags = toggleCapsLock ? 0 : caps
        recorder.recordKey(l, flags: command | finalFlags, label: "L", isRepeat: false)
        recorder.changeModifier(cmd, pressed: false, flags: finalFlags)

        let keys = recorder.keys
        #expect(keys.map(\.kind) == (toggleCapsLock ? [.modifierChord, .modifier, .key] : [.modifierChord, .key]))
        #expect(keys.first?.modifierChanges?.count == RecordedKey.modifierChangeLimit)
        #expect(keys.first?.modifierChanges?.compactMap(\.recordedInput).map(\.code) == [k])
        #expect(keys.last?.code == l)
        #expect(keys.last?.flags == command | finalFlags)
        #expect(keys.last?.label == "L")
        let finalReleases = RecordedKey.modifierChangesForReplay(keys).last
        #expect(finalReleases == [.init(code: cmd, pressed: false, flags: finalFlags)])
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
    }

    @Test func theFirstCapsLockToggleKeepsAFullModifierOnlyChord() {
        let cmd = UInt16(kVK_Command)
        let capsLock = UInt16(kVK_CapsLock)
        let caps = CGEventFlags.maskAlphaShift.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        for _ in 0..<15 {
            recorder.changeModifier(UInt16(kVK_Shift), pressed: true, flags: command | shift)
            recorder.changeModifier(UInt16(kVK_Shift), pressed: false, flags: command)
        }
        recorder.changeModifier(capsLock, pressed: true, flags: command | caps)
        recorder.changeModifier(cmd, pressed: false, flags: caps)

        #expect(recorder.keys.map(\.kind) == [.modifierChord, .modifier])
        #expect(recorder.keys.first?.modifierChanges?.count == RecordedKey.modifierChangeLimit)
        #expect(recorder.keys.last?.code == capsLock)
    }

    @Test(arguments: [false, true])
    func aFullModifierOnlyChordSurvivesTheNextModifierPress(confirmWhileHeld: Bool) {
        let cmd = UInt16(kVK_Command)
        let optionKey = UInt16(kVK_Option)
        let option = CGEventFlags.maskAlternate.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        for _ in 0..<15 {
            recorder.changeModifier(UInt16(kVK_Shift), pressed: true, flags: command | shift)
            recorder.changeModifier(UInt16(kVK_Shift), pressed: false, flags: command)
        }
        recorder.changeModifier(optionKey, pressed: true, flags: command | option)
        recorder.changeModifier(optionKey, pressed: false, flags: command)
        if !confirmWhileHeld { recorder.changeModifier(cmd, pressed: false, flags: 0) }

        let keys = recorder.finish()
        #expect(keys.map(\.kind) == [.modifierChord, .modifierChord])
        #expect(keys.first?.modifierChanges?.count == RecordedKey.modifierChangeLimit)
        #expect(keys.last?.modifierChanges == [
            .init(code: cmd, pressed: true, flags: command, splitBoundary: true),
            .init(code: optionKey, pressed: true, flags: command | option),
            .init(code: optionKey, pressed: false, flags: command),
            .init(code: cmd, pressed: false, flags: 0)
        ])
    }

    @Test(arguments: [false, true])
    func typingAfterASplitKeepsATapOrAnActiveModifierAsRecorded(optionStillHeld: Bool) throws {
        let cmd = UInt16(kVK_Command)
        let optionKey = UInt16(kVK_Option)
        let option = CGEventFlags.maskAlternate.rawValue
        let l = UInt16(kVK_ANSI_L)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        for _ in 0..<15 {
            recorder.changeModifier(UInt16(kVK_Shift), pressed: true, flags: command | shift)
            recorder.changeModifier(UInt16(kVK_Shift), pressed: false, flags: command)
        }
        recorder.changeModifier(optionKey, pressed: true, flags: command | option)
        if !optionStillHeld { recorder.changeModifier(optionKey, pressed: false, flags: command) }
        let keyFlags = optionStillHeld ? command | option : command
        recorder.recordKey(l, flags: keyFlags, label: "L", isRepeat: false)
        let preview = recorder.keys
        if optionStillHeld { recorder.changeModifier(optionKey, pressed: false, flags: command) }
        recorder.changeModifier(cmd, pressed: false, flags: 0)

        let keys = recorder.finish()
        #expect(keys == preview)
        #expect(keys.first?.modifierChanges?.count == RecordedKey.modifierChangeLimit)
        if optionStillHeld {
            #expect(keys.map(\.kind) == [.modifierChord, .key])
            #expect(keys.last == RecordedKey(kind: .key, code: l, flags: keyFlags, label: "L"))
        } else {
            #expect(keys.map(\.kind) == [.modifierChord, .modifierChord])
            #expect(keys.dropFirst().first?.modifierChanges == [
                .init(code: cmd, pressed: true, flags: command, splitBoundary: true),
                .init(code: optionKey, pressed: true, flags: command | option),
                .init(code: optionKey, pressed: false, flags: command),
                .init(code: l, pressed: true, flags: command, inputKind: .key, label: "L"),
                .init(code: cmd, pressed: false, flags: 0)
            ])
        }
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
    }

    @Test(arguments: [false, true])
    func typingAtTheModifierChangeLimitKeepsTheCompletedTaps(continuesTyping: Bool) throws {
        let cmd = UInt16(kVK_Command)
        let optionKey = UInt16(kVK_Option)
        let shiftKey = UInt16(kVK_Shift)
        let option = CGEventFlags.maskAlternate.rawValue
        let l = UInt16(kVK_ANSI_L)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        recorder.changeModifier(optionKey, pressed: true, flags: command | option)
        recorder.changeModifier(optionKey, pressed: false, flags: command)
        for _ in 0..<13 {
            recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
            recorder.changeModifier(shiftKey, pressed: false, flags: command)
        }
        recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
        recorder.recordKey(l, flags: command | shift, label: "L", isRepeat: false)
        let preview = recorder.keys
        recorder.changeModifier(shiftKey, pressed: false, flags: command)
        let m = UInt16(kVK_ANSI_M)
        if continuesTyping {
            recorder.changeModifier(optionKey, pressed: true, flags: command | option)
            recorder.changeModifier(optionKey, pressed: false, flags: command)
            recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
            recorder.recordKey(m, flags: command | shift, label: "M", isRepeat: false)
            recorder.changeModifier(shiftKey, pressed: false, flags: command)
        }
        recorder.changeModifier(cmd, pressed: false, flags: 0)

        let keys = recorder.finish()
        #expect(preview.map(\.kind) == [.modifierChord, .key])
        #expect(keys.first == preview.first)
        #expect(keys.map(\.kind) == (continuesTyping ? [.modifierChord, .key, .modifierChord] : [.modifierChord, .key]))
        let chord = try #require(keys.first?.modifierChanges)
        #expect(chord.map(\.code) == [cmd, optionKey, optionKey] + Array(repeating: shiftKey, count: 28) + [cmd])
        #expect(chord.last?.pressed == false)
        let firstInput = keys.dropFirst().first
        #expect(firstInput?.code == l)
        #expect(firstInput?.flags == command | shift)
        #expect(firstInput?.label == "L")
        if continuesTyping {
            let continued = try #require(keys.last?.modifierChanges)
            let input = try #require(continued.firstIndex(where: { $0.recordedInput?.code == m }))
            try #require(input > 0 && input + 1 < continued.count)
            #expect(Array(continued[(input - 1)...(input + 1)]) == [
                .init(code: shiftKey, pressed: true, flags: command | shift),
                .init(code: m, pressed: true, flags: command | shift, inputKind: .key, label: "M"),
                .init(code: shiftKey, pressed: false, flags: command)
            ])
        }
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
    }

    @Test func aCapsLockSplitKeepsHeldModifiersForTheNextChord() throws {
        let cmd = UInt16(kVK_Command)
        let shiftKey = UInt16(kVK_Shift)
        let capsLock = UInt16(kVK_CapsLock)
        let caps = CGEventFlags.maskAlphaShift.rawValue
        let l = UInt16(kVK_ANSI_L)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        for _ in 0..<15 {
            recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
            recorder.changeModifier(shiftKey, pressed: false, flags: command)
        }
        recorder.changeModifier(capsLock, pressed: true, flags: command | caps)
        recorder.changeModifier(shiftKey, pressed: true, flags: command | shift | caps)
        recorder.changeModifier(shiftKey, pressed: false, flags: command | caps)
        recorder.recordKey(l, flags: command | caps, label: "L", isRepeat: false)
        recorder.changeModifier(cmd, pressed: false, flags: caps)

        let keys = recorder.finish()
        #expect(keys.map(\.kind) == [.modifierChord, .modifier, .modifierChord])
        #expect(keys.last?.modifierChanges == [
            .init(code: cmd, pressed: true, flags: command | caps, splitBoundary: true),
            .init(code: shiftKey, pressed: true, flags: command | shift | caps),
            .init(code: shiftKey, pressed: false, flags: command | caps),
            .init(code: l, pressed: true, flags: command | caps, inputKind: .key, label: "L"),
            .init(code: cmd, pressed: false, flags: caps)
        ])
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
    }

    @Test func replayKeepsShiftHeldAcrossTheSplitUntilItsActualRelease() throws {
        let cmd = UInt16(kVK_Command)
        let shiftKey = UInt16(kVK_Shift)
        let l = UInt16(kVK_ANSI_L)
        let m = UInt16(kVK_ANSI_M)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        for _ in 0..<14 {
            recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
            recorder.changeModifier(shiftKey, pressed: false, flags: command)
        }
        recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
        recorder.recordKey(l, flags: command | shift, label: "L", isRepeat: false)
        recorder.changeModifier(shiftKey, pressed: false, flags: command)
        recorder.recordKey(m, flags: command, label: "M", isRepeat: false)
        recorder.changeModifier(cmd, pressed: false, flags: 0)

        let keys = recorder.finish()
        let stored = try JSONEncoder().encode(keys)
        let restored = try JSONDecoder().decode([RecordedKey].self, from: stored)
        let groups = RecordedKey.modifierChangesForReplay(restored)
        let first = try #require(groups.first)
        let last = try #require(groups.last)
        #expect(restored.dropFirst().first?.code == l)
        #expect(first.last == .init(code: shiftKey, pressed: true, flags: command | shift))
        #expect(last.first == .init(code: shiftKey, pressed: false, flags: command))
        #expect(last.dropFirst().first?.recordedInput?.code == m)
        #expect(groups.flatMap { $0 }.filter { $0.code == shiftKey && $0.pressed }.count == 15)
    }

    @Test(arguments: [false, true])
    func replayReleasesHeldModifiersAfterTheFinalKeyAtASplit(releaseCommandFirst: Bool) throws {
        let cmd = UInt16(kVK_Command)
        let shiftKey = UInt16(kVK_Shift)
        let l = UInt16(kVK_ANSI_L)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        for _ in 0..<14 {
            recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
            recorder.changeModifier(shiftKey, pressed: false, flags: command)
        }
        recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
        recorder.recordKey(l, flags: command | shift, label: "L", isRepeat: false)
        let releases: [RecordedKey.ChordEvent] = releaseCommandFirst ? [
            .init(code: cmd, pressed: false, flags: shift),
            .init(code: shiftKey, pressed: false, flags: 0)
        ] : [
            .init(code: shiftKey, pressed: false, flags: command),
            .init(code: cmd, pressed: false, flags: 0)
        ]
        for release in releases {
            recorder.changeModifier(release.code, pressed: release.pressed, flags: release.flags)
        }
        let saved = try JSONEncoder().encode(recorder.finish())
        let keys = try JSONDecoder().decode([RecordedKey].self, from: saved)
        #expect(keys.map(\.kind) == [.modifierChord, .key])
        #expect(keys.last?.code == l)
        let groups = RecordedKey.modifierChangesForReplay(keys)
        #expect(groups.first?.last == .init(code: shiftKey, pressed: true, flags: command | shift))
        #expect(groups.last == releases)
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
    }

    @Test func canConfirmAfterTappingOptionWhileCommandIsStillHeld() throws {
        let cmd = UInt16(kVK_Command)
        let optionKey = UInt16(kVK_Option)
        let option = CGEventFlags.maskAlternate.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        recorder.changeModifier(optionKey, pressed: true, flags: command | option)
        recorder.changeModifier(optionKey, pressed: false, flags: command)
        let preview = recorder.keys
        let keys = recorder.finish()

        #expect(preview == keys)
        #expect(keys.first?.modifierChanges == [
            .init(code: cmd, pressed: true, flags: command),
            .init(code: optionKey, pressed: true, flags: command | option),
            .init(code: optionKey, pressed: false, flags: command),
            .init(code: cmd, pressed: false, flags: 0)
        ])
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
    }

    @Test func replayKeepsModifiersHeldWhileTypingContinuesAfterASplit() throws {
        let cmd = UInt16(kVK_Command)
        let shiftKey = UInt16(kVK_Shift)
        let l = UInt16(kVK_ANSI_L)
        let m = UInt16(kVK_ANSI_M)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        for _ in 0..<14 {
            recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
            recorder.changeModifier(shiftKey, pressed: false, flags: command)
        }
        recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
        recorder.recordKey(l, flags: command | shift, label: "L", isRepeat: false)
        recorder.recordKey(m, flags: command | shift, label: "M", isRepeat: false)
        recorder.changeModifier(cmd, pressed: false, flags: shift)
        recorder.changeModifier(shiftKey, pressed: false, flags: 0)

        let stored = try JSONEncoder().encode(recorder.finish())
        let keys = try JSONDecoder().decode([RecordedKey].self, from: stored)
        #expect(keys.map(\.kind) == [.modifierChord, .key, .key])
        #expect(keys.dropFirst().map(\.code) == [l, m])
        #expect(keys.dropFirst().map(\.flags) == [command | shift, command | shift])
        let replay = RecordedKey.modifierChangesForReplay(keys)
        #expect(replay.first?.last == .init(code: shiftKey, pressed: true, flags: command | shift))
        #expect(replay.dropFirst().first?.isEmpty == true)
        #expect(replay.last == [
            .init(code: cmd, pressed: false, flags: shift),
            .init(code: shiftKey, pressed: false, flags: 0)
        ])
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
    }

    @Test func keyboardConfirmationDoesNotSaveItsControlPress() throws {
        let cmd = UInt16(kVK_Command)
        let opt = UInt16(kVK_Option)
        let ctrl = UInt16(kVK_Control)
        let option = CGEventFlags.maskAlternate.rawValue
        let control = CGEventFlags.maskControl.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        recorder.changeModifier(opt, pressed: true, flags: command | option)
        recorder.changeModifier(opt, pressed: false, flags: command)
        var mouseConfirmation = recorder
        recorder.changeModifier(ctrl, pressed: true, flags: command | control)
        recorder.changeModifier(cmd, pressed: false, flags: control)

        #expect(recorder.finishConfirmingWithControl() == mouseConfirmation.finish())
    }

    @Test func keyboardConfirmationKeepsControlWhenItWasUsedInTheRecording() {
        let ctrl = UInt16(kVK_Control)
        let control = CGEventFlags.maskControl.rawValue
        let k = UInt16(kVK_ANSI_K)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(ctrl, pressed: true, flags: control)
        recorder.recordKey(k, flags: control, label: "K", isRepeat: false)

        #expect(recorder.finishConfirmingWithControl() == [.init(kind: .key, code: k, flags: control, label: "K")])
    }

    @Test(arguments: [false, true])
    func keyboardConfirmationKeepsTheOtherControlUntilItsRelease(confirmWithLeft: Bool) {
        let cmd = UInt16(kVK_Command)
        let opt = UInt16(kVK_Option)
        let option = CGEventFlags.maskAlternate.rawValue
        let control = CGEventFlags.maskControl.rawValue
        let recordedSide = UInt16(confirmWithLeft ? kVK_RightControl : kVK_Control)
        let confirmSide = UInt16(confirmWithLeft ? kVK_Control : kVK_RightControl)
        let recordedFlags = control | UInt64(confirmWithLeft ? NX_DEVICERCTLKEYMASK : NX_DEVICELCTLKEYMASK)
        let confirmFlags = control | UInt64(confirmWithLeft ? NX_DEVICELCTLKEYMASK : NX_DEVICERCTLKEYMASK)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(recordedSide, pressed: true, flags: recordedFlags)
        recorder.changeModifier(cmd, pressed: true, flags: command | recordedFlags)
        recorder.changeModifier(opt, pressed: true, flags: command | recordedFlags | option)
        recorder.changeModifier(opt, pressed: false, flags: command | recordedFlags)
        var mouseConfirmation = recorder
        mouseConfirmation.changeModifier(cmd, pressed: false, flags: recordedFlags)
        mouseConfirmation.changeModifier(recordedSide, pressed: false, flags: 0)

        recorder.changeModifier(confirmSide, pressed: true, flags: command | recordedFlags | confirmFlags)
        recorder.changeModifier(cmd, pressed: false, flags: recordedFlags | confirmFlags)
        recorder.changeModifier(recordedSide, pressed: false, flags: confirmFlags)
        #expect(recorder.finishConfirmingWithControl() == mouseConfirmation.finish())
    }

    @Test func aModifierTapSurvivesTypingBeforeTheOrdinaryChordEnds() throws {
        let cmd = UInt16(kVK_Command)
        let optionKey = UInt16(kVK_Option)
        let option = CGEventFlags.maskAlternate.rawValue
        let l = UInt16(kVK_ANSI_L)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        recorder.changeModifier(optionKey, pressed: true, flags: command | option)
        recorder.changeModifier(optionKey, pressed: false, flags: command)
        recorder.recordKey(l, flags: command, label: "L", isRepeat: false)
        let preview = recorder.keys
        recorder.changeModifier(cmd, pressed: false, flags: 0)

        let keys = recorder.finish()
        #expect(keys == preview)
        #expect(keys.first?.modifierChanges == [
            .init(code: cmd, pressed: true, flags: command),
            .init(code: optionKey, pressed: true, flags: command | option),
            .init(code: optionKey, pressed: false, flags: command),
            .init(code: l, pressed: true, flags: command, inputKind: .key, label: "L"),
            .init(code: cmd, pressed: false, flags: 0)
        ])
        #expect(keys.map(\.kind) == [.modifierChord])
        #expect(try Action(preset: .custom, recordedKeys: keys).execution() == .recordedKeys(keys))
    }

    @Test func keepsShiftHeldAcrossALetterAfterTappingOption() throws {
        let cmd = UInt16(kVK_Command)
        let optionKey = UInt16(kVK_Option)
        let shiftKey = UInt16(kVK_Shift)
        let option = CGEventFlags.maskAlternate.rawValue
        let l = UInt16(kVK_ANSI_L)
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(cmd, pressed: true, flags: command)
        recorder.changeModifier(optionKey, pressed: true, flags: command | option)
        recorder.changeModifier(optionKey, pressed: false, flags: command)
        recorder.changeModifier(shiftKey, pressed: true, flags: command | shift)
        recorder.recordKey(l, flags: command | shift, label: "L", isRepeat: false)
        let preview = recorder.keys
        recorder.changeModifier(shiftKey, pressed: false, flags: command)
        recorder.changeModifier(cmd, pressed: false, flags: 0)

        let keys = recorder.finish()
        #expect(keys == preview)
        let action = Action(preset: .custom, recordedKeys: keys)
        let saved = try JSONEncoder().encode(action)
        let restored = try JSONDecoder().decode(Action.self, from: saved)
        #expect(try restored.execution() == .recordedKeys(keys))
        #expect(keys.first?.modifierChanges?.map(\.code) == [cmd, optionKey, optionKey, shiftKey, l, shiftKey, cmd])
        #expect(keys.first?.modifierChanges?.map(\.pressed) == [true, true, false, true, true, false, false])
    }

    @Test func showsAnExplicitFnWithoutRelabelingSpecialKeys() {
        let fn = CGEventFlags.maskSecondaryFn.rawValue
        let letter = RecordedKey(kind: .key, code: UInt16(kVK_ANSI_A), flags: command | fn, label: "A")
        let arrow = RecordedKey(kind: .key, code: UInt16(kVK_UpArrow), flags: fn, label: "↑")
        let bare = RecordedKey(kind: .key, code: UInt16(kVK_ANSI_A), flags: 0, label: "A")
        #expect(letter.displayName == "⌘Fn+A")
        #expect(WheelHotkey(recording: letter)?.label == letter.displayName)
        #expect(arrow.displayName == "↑")
        #expect(bare.displayName == "A")

        let function = UInt16(kVK_Function)
        let optionKey = UInt16(kVK_Option)
        let option = CGEventFlags.maskAlternate.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(function, pressed: true, flags: fn)
        recorder.changeModifier(optionKey, pressed: true, flags: fn | option)
        recorder.changeModifier(optionKey, pressed: false, flags: fn)
        recorder.recordKey(bare.code, flags: fn, label: "A", isRepeat: false)
        recorder.changeModifier(function, pressed: false, flags: 0)
        #expect(recorder.keys.first?.displayName == "Fn + ⌥ + A")
    }

    @Test func showsFnOnAModifierTapWhenFnWasAlreadyHeld() throws {
        let optionKey = UInt16(kVK_Option)
        let option = CGEventFlags.maskAlternate.rawValue
        let fn = CGEventFlags.maskSecondaryFn.rawValue
        var recorder = KeySequenceRecorder()
        recorder.changeModifier(optionKey, pressed: true, flags: fn | option)
        recorder.changeModifier(optionKey, pressed: false, flags: fn)
        let tap = try #require(recorder.finish().first)
        #expect(tap.kind == .modifier)
        #expect(tap.displayName == "Fn+⌥")

        let function = RecordedKey(kind: .modifier, code: UInt16(kVK_Function), flags: fn, label: "Fn")
        #expect(function.displayName == "Fn")
    }

    @Test func aSavedModifierGroupShowsFnThatWasAlreadyHeld() throws {
        let cmd = UInt16(kVK_Command)
        let optionKey = UInt16(kVK_Option)
        let option = CGEventFlags.maskAlternate.rawValue
        let fn = CGEventFlags.maskSecondaryFn.rawValue
        let oldRecording = RecordedKey(kind: .modifierChord, code: cmd, flags: 0, label: "⌘ + ⌥", modifierChanges: [
            .init(code: cmd, pressed: true, flags: fn | command),
            .init(code: optionKey, pressed: true, flags: fn | command | option),
            .init(code: optionKey, pressed: false, flags: fn | command),
            .init(code: cmd, pressed: false, flags: fn)
        ])
        let saved = try JSONEncoder().encode(oldRecording)
        let restored = try JSONDecoder().decode(RecordedKey.self, from: saved)
        #expect(restored.displayName == "Fn + ⌘ + ⌥")
        #expect(restored == oldRecording)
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
