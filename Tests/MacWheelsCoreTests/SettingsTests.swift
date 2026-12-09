import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
@testable import MacWheelsCore

struct SettingsTests {
    @Test func readsAnExistingVersionTwoWheelAndPassThroughWithoutRewritingTheFile() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let current = directory.appending(path: "settings-v2.json")
        let original = Data(#"""
        {
          "buttonFourWheelID": "00000000-0000-0000-0000-000000000004",
          "wheels": [{
            "id": "00000000-0000-0000-0000-000000000004",
            "name": "Windows",
            "actions": [0, {"preset": "showDesktop", "shortcut": ""}]
          }]
        }
        """#.utf8)
        try original.write(to: current)

        let settings = try SettingsStore.load(from: directory)
        let wheel = try #require(settings.wheel(for: .four))
        #expect(wheel[.up].preset == .showDesktop)
        #expect(settings.binding(for: .four) == .openWheel(wheel.id))
        #expect(settings.binding(for: .five) == .passThrough)
        #expect(try Data(contentsOf: current) == original)
    }

    @Test func savesARecordedMouseActionAlongsideAnExistingWheel() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var settings = Settings()
        let wheel = try #require(settings.wheel(for: .five))
        let recorded = RecordedKey(
            kind: .key, code: UInt16(kVK_ANSI_T),
            flags: CGEventFlags.maskCommand.rawValue | CGEventFlags.maskShift.rawValue, label: "T"
        )
        let action = Action(preset: .custom, recordedKeys: [recorded])
        settings.assign(.runAction(action), to: .four)
        try SettingsStore.save(settings, to: directory)

        var restored = try SettingsStore.load(from: directory)
        #expect(restored.binding(for: .four) == .runAction(action))
        #expect(try action.execution() == .recordedKeys([recorded]))
        #expect(restored.wheelID(for: .four) == nil)
        #expect(restored.binding(for: .five) == .openWheel(wheel.id))
        #expect(restored.wheel(for: .five) == wheel)

        restored.assign(wheel.id, to: .four)
        #expect(restored.binding(for: .four) == .openWheel(wheel.id))
        restored.assign(nil, to: .four)
        #expect(restored.binding(for: .four) == .passThrough)
        #expect(restored.binding(for: .five) == .openWheel(wheel.id))
    }

    @Test func refusesToSaveAnEmptyOrInvalidDirectAction() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try SettingsStore.save(Settings(), to: directory)

        for action in [Action(), Action(preset: .custom, shortcut: "Cmd+Volcano")] {
            var settings = Settings()
            settings.assign(.runAction(action), to: .five)
            do {
                try SettingsStore.save(settings, to: directory)
                Issue.record("Expected an invalid direct action to prevent saving")
            } catch {
                #expect(error.localizedDescription.contains("Button 5"))
            }
        }
        #expect(try SettingsStore.load(from: directory) == Settings())
    }

    @Test func settingsRoundTripKeepsAdditionalWheelsAndPassThrough() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        var settings = try SettingsStore.load(from: directory)
        let first = try #require(settings.wheel(for: .four))
        let second = try #require(settings.wheel(for: .five))
        #expect(first[.up].preset == .missionControl)
        #expect(second[.up].preset == .volumeUp)

        for index in 0..<40 {
            var wheel = Wheel(name: "Extra \(index)", keyboardShortcut: hotkey(UInt16(index) + 200))
            wheel[.up] = Action(preset: .custom, shortcut: "Cmd+K, Cmd+C")
            settings.wheels.append(wheel)
        }
        let last = try #require(settings.wheels.last)
        settings.assign(last.id, to: .five)
        settings.assign(nil, to: .four)

        try SettingsStore.save(settings, to: directory)
        let restored = try SettingsStore.load(from: directory)
        #expect(restored == settings)
        #expect(restored.wheels.count == 42)
        #expect(restored.wheel(for: .four) == nil)
        #expect(restored.wheel(for: .five) == last)
    }

    @Test func migratesLegacyCommandsHotkeyAndDisabledMouseWithoutChangingTheOldFile() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacyURL = directory.appending(path: "settings-v1.json")
        let original = Data(#"""
        {
          "buttonFour": { "enabled": false, "keyboardShortcut": {"keyCode": 6, "modifiers": 1048576, "keyLabel": "Z"},
            "actions": [0, {"preset": "custom", "shortcut": "Cmd+K", "customName": "Quick Note", "customIcon": "📝"}] },
          "buttonFive": { "enabled": true, "actions": [2, {"preset": "forward", "shortcut": ""}] }
        }
        """#.utf8)
        try original.write(to: legacyURL)

        let migrated = try SettingsStore.load(from: directory)
        #expect(migrated.wheels.count == 2)
        #expect(migrated.wheel(for: .four) == nil)
        #expect(migrated.wheel(for: .five)?[.right].preset == .forward)
        let disabled = try #require(migrated.wheels.first)
        #expect(disabled.keyboardShortcut?.label == "⌘Z")
        #expect(disabled[.up].wheelLabel == "Quick Note")
        #expect(disabled[.up].customIcon == "📝")
        #expect(try disabled[.up].execution() == .shortcuts([Shortcut(kVK_ANSI_K, .command)]))
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "settings-v2.json").path))

        var changed = migrated
        changed.wheels[0].name = "Writing"
        try SettingsStore.save(changed, to: directory)
        #expect(try Data(contentsOf: legacyURL) == original)
        #expect(try SettingsStore.load(from: directory) == changed)
    }

    @Test func duplicateOrMissingNewHotkeyFailsValidation() throws {
        var settings = Settings()
        settings.wheels.append(Wheel(name: "New Wheel"))
        #expect(throws: (any Error).self) { try settings.validate() }

        settings.wheels[2].keyboardShortcut = hotkey(UInt16(kVK_ANSI_X))
        try settings.validate()
        settings.wheels[0].keyboardShortcut = hotkey(UInt16(kVK_ANSI_X), label: "Other label")
        #expect(throws: (any Error).self) { try settings.validate() }
    }

    @Test func deletingAWheelClearsBothReferencingMouseButtons() throws {
        var settings = Settings()
        let id = try #require(settings.wheel(for: .four)?.id)
        settings.assign(id, to: .five)
        settings.removeWheel(id)
        #expect(settings.wheel(for: .four) == nil)
        #expect(settings.wheel(for: .five) == nil)
        #expect(settings.wheels.count == 1)
        try settings.validate()
    }

    @Test func invalidActionNamesItsWheelAndSlotAndPreservesTheSavedSettings() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try SettingsStore.save(Settings(), to: directory)
        var invalid = Settings()
        invalid.wheels[1].name = "Media"
        invalid.wheels[1][.down] = Action(preset: .custom, shortcut: "Cmd+Volcano")
        do {
            try SettingsStore.save(invalid, to: directory)
            Issue.record("Expected the invalid shortcut to prevent saving")
        } catch {
            #expect(error.localizedDescription.contains("Media"))
            #expect(error.localizedDescription.contains("Down"))
        }
        #expect(try SettingsStore.load(from: directory) == Settings())
    }

    @Test func malformedCurrentSettingsDoNotFallBackOrOverwriteEitherFile() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = directory.appending(path: "settings-v1.json")
        let current = directory.appending(path: "settings-v2.json")
        let oldData = Data(#"{"buttonFour":{"enabled":true,"actions":[]},"buttonFive":{"enabled":true,"actions":[]}}"#.utf8)
        try oldData.write(to: legacy)
        try Data("{".utf8).write(to: current)
        #expect(throws: (any Error).self) { try SettingsStore.load(from: directory) }
        #expect(try Data(contentsOf: legacy) == oldData)
        #expect(try String(contentsOf: current, encoding: .utf8) == "{")
    }

    private func hotkey(_ key: UInt16, label: String = "Test") -> WheelHotkey? {
        WheelHotkey(recording: RecordedKey(kind: .key, code: key, flags: CGEventFlags.maskControl.rawValue, label: label))
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }
}
