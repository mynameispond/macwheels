import Carbon.HIToolbox
import CoreGraphics
import Darwin
import Foundation
import Testing
@testable import MacWheelsCore

struct SettingsTests {
    @Test(arguments: ["settings-v2.json", "Settings-v2.json", "shared.json"])
    func aLocatedSaveKeepsTheFileLinkAndUpdatesItsPhysicalTarget(targetName: String) throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fs = FileManager.default
        let profile = root.appending(path: "profile", directoryHint: .isDirectory)
        let otherProfile = root.appending(path: "other-profile", directoryHint: .isDirectory)
        let shared = root.appending(path: "shared", directoryHint: .isDirectory)
        try fs.createDirectory(at: profile, withIntermediateDirectories: true)
        try fs.createDirectory(at: otherProfile, withIntermediateDirectories: true)
        try SettingsStore.save(Settings(), to: shared)
        let link = profile.appending(path: "settings-v2.json")
        let target = shared.appending(path: targetName)
        let standard = shared.appending(path: "settings-v2.json")
        if targetName != "settings-v2.json" {
            let staging = shared.appending(path: "rename-fixture.json")
            try fs.moveItem(at: standard, to: staging)
            try fs.moveItem(at: staging, to: target)
        }
        let relativePath = "../shared/\(targetName)"
        var attributes = stat()
        try #require(stat(target.path, &attributes) == 0)
        let groupCount = getgroups(0, nil)
        try #require(groupCount >= 0)
        var groups = [gid_t](repeating: 0, count: Int(groupCount))
        let readCount = groups.withUnsafeMutableBufferPointer { getgroups(groupCount, $0.baseAddress) }
        try #require(readCount == groupCount)
        let originalGroup = ([getegid()] + groups).first(where: { $0 != attributes.st_gid }) ?? attributes.st_gid
        try #require(chown(target.path, uid_t.max, originalGroup) == 0)
        let tagName = "com.apple.metadata:_kMDItemUserTags"
        let tag = try PropertyListSerialization.data(fromPropertyList: ["MacWheels Test\n0"], format: .binary, options: 0)
        try #require(tag.withUnsafeBytes { setxattr(target.path, tagName, $0.baseAddress, $0.count, 0, 0) } == 0)
        let chmod = Process()
        chmod.executableURL = URL(filePath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone deny execute", target.path]
        try chmod.run()
        chmod.waitUntilExit()
        try #require(chmod.terminationStatus == 0)
        let originalACL = try aclText(at: target)
        try fs.createSymbolicLink(atPath: link.path, withDestinationPath: relativePath)
        try fs.createSymbolicLink(at: otherProfile.appending(path: "settings-v2.json"), withDestinationURL: target)

        var location = try SettingsStore.Location(profile)
        var other = try SettingsStore.Location(otherProfile)
        #expect(location.lockIdentity == other.lockIdentity)
        if fs.fileExists(atPath: standard.path) {
            #expect(location.lockIdentity == (try SettingsStore.Location(shared)).lockIdentity)
        }
        var draft = try location.load()
        draft.wheels[0].name = "Saved to the shared target"
        try location.save(draft)

        #expect(try fs.destinationOfSymbolicLink(atPath: link.path) == relativePath)
        #expect(try other.load() == draft)
        #expect(try location.load() == draft)
        #expect(try FileManager.default.contentsOfDirectory(atPath: profile.path) == ["settings-v2.json"])
        #expect(try Data(contentsOf: target) == Data(contentsOf: link))
        try #require(stat(target.path, &attributes) == 0)
        #expect(attributes.st_gid == originalGroup)
        var savedTag = Data(count: tag.count)
        let size = savedTag.withUnsafeMutableBytes { getxattr(target.path, tagName, $0.baseAddress, $0.count, 0, 0) }
        #expect(size == tag.count)
        #expect(savedTag == tag)
        #expect(try aclText(at: target) == originalACL)

        var updated = draft
        updated.wheels[1].name = "Changed through the other link"
        try other.save(updated)
        #expect(throws: SettingsStore.SaveConflict.self) { try location.save(draft) }
        #expect(try location.load() == updated)
    }

    private func aclText(at url: URL) throws -> String {
        let acl = try #require(acl_get_file(url.path, ACL_TYPE_EXTENDED))
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        let text = try #require(acl_to_text(acl, nil))
        defer { acl_free(text) }
        return String(cString: text)
    }

    @Test func addingAStandardAliasKeepsTheExistingSettingsLock() throws {
        let root = temporaryDirectory()
        let fs = FileManager.default
        defer { try? fs.removeItem(at: root) }
        let shared = root.appending(path: "shared", directoryHint: .isDirectory)
        let profile = root.appending(path: "profile", directoryHint: .isDirectory)
        try fs.createDirectory(at: profile, withIntermediateDirectories: true)
        try SettingsStore.save(Settings(), to: shared)
        let standard = shared.appending(path: "settings-v2.json")
        let target = shared.appending(path: "shared.json")
        try fs.moveItem(at: standard, to: target)
        try fs.createSymbolicLink(at: profile.appending(path: "settings-v2.json"), withDestinationURL: target)

        var first = try SettingsStore.Location(profile)
        let settings = try first.load()
        try fs.createSymbolicLink(atPath: standard.path, withDestinationPath: "shared.json")

        var later = try SettingsStore.Location(shared)
        #expect(later.lockIdentity == first.lockIdentity)
        #expect(try later.load() == settings)
    }

    @Test func retargetingTheSettingsFileLinkKeepsBothStoresUntouched() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fs = FileManager.default
        let profile = root.appending(path: "profile", directoryHint: .isDirectory)
        let first = root.appending(path: "first", directoryHint: .isDirectory)
        let second = root.appending(path: "second", directoryHint: .isDirectory)
        try fs.createDirectory(at: profile, withIntermediateDirectories: true)
        try SettingsStore.save(Settings(), to: first)
        try SettingsStore.save(Settings(), to: second)
        let link = profile.appending(path: "settings-v2.json")
        try fs.createSymbolicLink(at: link, withDestinationURL: first.appending(path: "settings-v2.json"))
        var location = try SettingsStore.Location(profile)
        var draft = try location.load()
        draft.wheels[0].name = "Original location"
        try fs.removeItem(at: link)
        try fs.createSymbolicLink(at: link, withDestinationURL: second.appending(path: "settings-v2.json"))

        #expect(throws: (any Error).self) { try location.save(draft) }
        #expect(throws: (any Error).self) { try location.load() }
        #expect(try SettingsStore.load(from: first) == Settings())
        #expect(try SettingsStore.load(from: second) == Settings())
    }
    @Test func aStaleDraftCannotOverwriteDifferentSettingsInTheSameDirectory() throws {
        let store = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: store) }
        try SettingsStore.save(Settings(), to: store)
        var location = try SettingsStore.Location(store)
        let original = try location.load()
        var external = original
        external.wheels[1].name = "Changed outside MacWheels"
        try SettingsStore.save(external, to: store)

        var draft = original
        draft.wheels[0].name = "Changed in MacWheels"
        #expect(throws: SettingsStore.SaveConflict.self) { try location.save(draft) }
        #expect(try SettingsStore.load(from: store) == external)

        var reloaded = try location.load()
        reloaded.wheels[0].name = draft.wheels[0].name
        try location.save(reloaded)
        #expect(try location.load() == reloaded)
    }

    @Test func aFirstSaveCannotOverwriteAFileThatAppearedAfterLoadingDefaults() throws {
        let store = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: store) }
        var location = try SettingsStore.Location(store)
        var draft = try location.load()
        let external = draft
        try SettingsStore.save(external, to: store)
        draft.wheels[0].name = "Fresh draft"

        #expect(throws: SettingsStore.SaveConflict.self) { try location.save(draft) }
        #expect(try SettingsStore.load(from: store) == external)
    }

    @Test func aLegacyFileConflictBlocksMigrationUntilTheNewRevisionIsLoaded() throws {
        let store = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: store) }
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        let legacy = store.appending(path: "settings-v1.json")
        let current = store.appending(path: "settings-v2.json")
        let original = Data(#"{"buttonFour":{"enabled":true,"actions":[]},"buttonFive":{"enabled":true,"actions":[]}}"#.utf8)
        let external = Data(#"{"buttonFour":{"enabled":false,"actions":[]},"buttonFive":{"enabled":true,"actions":[]}}"#.utf8)
        try original.write(to: legacy)
        var location = try SettingsStore.Location(store)
        let stale = try location.load()
        try external.write(to: legacy)

        #expect(throws: SettingsStore.SaveConflict.self) { try location.save(stale) }
        #expect(!FileManager.default.fileExists(atPath: current.path))

        let latest = try location.load()
        #expect(latest.binding(for: .four) == .passThrough)
        try location.save(latest)
        #expect(try Data(contentsOf: legacy) == external)
        #expect(try location.load() == latest)
    }

    @Test func aDanglingSettingsFileLinkIsReportedAsUnreadable() throws {
        let store = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: store) }
        let fs = FileManager.default
        try fs.createDirectory(at: store, withIntermediateDirectories: true)
        let link = store.appending(path: "settings-v2.json")
        try fs.createSymbolicLink(at: link, withDestinationURL: store.appending(path: "missing.json"))
        var location = try SettingsStore.Location(store)

        #expect(throws: (any Error).self) { try location.load() }
        #expect(throws: SettingsStore.SaveConflict.self) { try location.save(Settings()) }
        #expect(try fs.destinationOfSymbolicLink(atPath: link.path).hasSuffix("/missing.json"))
    }
    @Test(arguments: [false, true])
    func refusesMissingSymlinkTargetUntilItIsAvailable(linkIsParent: Bool) throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appending(path: "store", directoryHint: .isDirectory)
        let alias = directory.appending(path: "profile", directoryHint: .isDirectory)
        try manager.createSymbolicLink(at: alias, withDestinationURL: target)
        let settings = linkIsParent ? alias.appending(path: "MacWheels") : alias

        #expect(throws: (any Error).self) { try SettingsStore.resolvedDirectory(settings) }
        #expect(!manager.fileExists(atPath: target.path))

        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let physical = linkIsParent ? target.appending(path: "MacWheels") : target
        let resolved = try SettingsStore.resolvedDirectory(settings)
        #expect(resolved.path == (try SettingsStore.resolvedDirectory(physical)).path)
        #expect(try SettingsStore.load(from: resolved) == Settings())
    }

    @Test func missingSettingsDirectoryKeepsOnePathAfterItIsCreated() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appending(path: "Application Support/MacWheels", directoryHint: .isDirectory)
        let before = try SettingsStore.resolvedDirectory(settings)
        #expect(try SettingsStore.load(from: before) == Settings())

        try SettingsStore.save(Settings(), to: before)
        #expect((try SettingsStore.resolvedDirectory(settings)).path == before.path)
    }

    @Test func refusesASymlinkWhoseTargetIsAFile() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appending(path: "file")
        let alias = directory.appending(path: "MacWheels", directoryHint: .isDirectory)
        try Data().write(to: target)
        try manager.createSymbolicLink(at: alias, withDestinationURL: target)

        #expect(throws: (any Error).self) { try SettingsStore.resolvedDirectory(alias) }
    }

    @Test func aRunningAppCannotSaveWhenItsSettingsDirectoryDisappearsOrIsReplaced() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = FileManager.default
        let online = directory.appending(path: "online", directoryHint: .isDirectory)
        let offline = directory.appending(path: "offline", directoryHint: .isDirectory)
        let store = online.appending(path: "MacWheels", directoryHint: .isDirectory)
        let original = Settings()
        try SettingsStore.save(original, to: store)
        var location = try SettingsStore.Location(store)
        var draft = original
        draft.wheels[0].name = "Change queued while disconnected"
        try manager.moveItem(at: online, to: offline)

        #expect(throws: (any Error).self) { try location.save(draft) }
        #expect(!manager.fileExists(atPath: online.path))
        #expect(throws: (any Error).self) { try location.load() }

        try SettingsStore.save(original, to: store)
        #expect(throws: (any Error).self) { try location.save(draft) }
        #expect(try SettingsStore.load(from: store) == original)
        try manager.removeItem(at: online)
        try manager.moveItem(at: offline, to: online)
        try location.save(draft)
        #expect(try location.load() == draft)
    }

    @Test func aFreshSettingsLocationCanSaveOnceAndThenProtectItsDirectory() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = FileManager.default
        let store = directory.appending(path: "Application Support/MacWheels", directoryHint: .isDirectory)
        var location = try SettingsStore.Location(store)
        #expect(try location.load() == Settings())

        try location.save(Settings())
        #expect(try location.load() == Settings())
        let moved = directory.appending(path: "moved", directoryHint: .isDirectory)
        try manager.moveItem(at: store, to: moved)
        #expect(throws: (any Error).self) { try location.save(Settings()) }
        #expect(!manager.fileExists(atPath: store.path))
    }

    @Test func aFreshSettingsLocationPinsAnExternallyRestoredStoreWhenItLoads() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "MacWheels", directoryHint: .isDirectory)
        var location = try SettingsStore.Location(store)
        #expect(try location.load() == Settings())

        var restored = Settings()
        restored.wheels[0].name = "Restored"
        try SettingsStore.save(restored, to: store)
        #expect(try location.load() == restored)
        try FileManager.default.moveItem(at: store, to: directory.appending(path: "moved"))
        try SettingsStore.save(Settings(), to: store)
        #expect(throws: (any Error).self) { try location.save(restored) }
        #expect(try SettingsStore.load(from: store) == Settings())
    }

    @Test func aLocatedSavePreservesExistingFilePermissions() throws {
        let store = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: store) }
        try SettingsStore.save(Settings(), to: store)
        let file = store.appending(path: "settings-v2.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        var location = try SettingsStore.Location(store)
        try location.save(Settings())
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o640)
    }

    @Test(arguments: [false, true])
    func aLocatedSaveOnlyNeedsSearchAndWriteAccessToAnExistingDirectory(firstSave: Bool) throws {
        let directory = temporaryDirectory()
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? manager.removeItem(at: directory)
        }
        let store = firstSave ? directory.appending(path: "Application Support/MacWheels") : directory
        if !firstSave { try SettingsStore.save(Settings(), to: store) }
        try manager.setAttributes([.posixPermissions: 0o300], ofItemAtPath: directory.path)
        var location = try SettingsStore.Location(store)

        var settings = Settings()
        settings.wheels[0].name = "Saved without listing"
        try location.save(settings)
        #expect(try location.load() == settings)
    }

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

    @Test(arguments: ["https://example.com:65536/", "https://[invalid]/",
                      "https://\(String(repeating: "a", count: 64)).example/"])
    func legacyInvalidWebsiteLoadsForEditingButCannotBeSaved(_ target: String) throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appending(path: "settings-v2.json")

        var oldSettings = Settings()
        oldSettings.wheels[0][.up] = Action(preset: .openWebsite, target: target)
        oldSettings.assign(.runAction(Action(preset: .copy)), to: .five)
        let original = try JSONEncoder().encode(oldSettings)
        try original.write(to: path)
        var loaded = try SettingsStore.load(from: directory)
        #expect(loaded == oldSettings)
        #expect(throws: (any Error).self) { try SettingsStore.save(loaded, to: directory) }
        #expect(try Data(contentsOf: path) == original)

        loaded.wheels[0][.up].target = "https://example.com:443/"
        try SettingsStore.save(loaded, to: directory)
        #expect(try SettingsStore.load(from: directory) == loaded)
    }

    private func hotkey(_ key: UInt16, label: String = "Test") -> WheelHotkey? {
        WheelHotkey(recording: RecordedKey(kind: .key, code: key, flags: CGEventFlags.maskControl.rawValue, label: label))
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }
}
