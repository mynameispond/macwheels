import Carbon.HIToolbox
import Foundation
import Testing
@testable import MacWheelsCore

struct ActionExecutionTests {
    @Test func localTargetsAcceptFileNamesWithJoinedEmoji() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "Family 👨‍👩‍👧‍👦.txt")
        try Data().write(to: file)
        #expect(try Action(preset: .openFile, target: file.path).execution() == .open(file))

        let app = directory.appending(path: "Family 👨‍👩‍👧‍👦.app", directoryHint: .isDirectory)
        #expect(try Action(preset: .openApp, target: app.path).execution() == .openApplication(app))
        #expect(throws: (any Error).self) { try Action(preset: .openFile, target: "/tmp/Bad\u{0000}name").execution() }
        #expect(throws: (any Error).self) { try Action(preset: .openFile, target: "/tmp/Bad\u{202E}name").execution() }
    }
    @Test func localTargetsAcceptNamesWithAZeroWidthNonJoiner() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "می\u{200C}خواهم"
        let file = directory.appending(path: name + ".txt")
        try Data().write(to: file)
        #expect(try Action(preset: .openFile, target: file.path).execution() == .open(file))
        let app = directory.appending(path: name + ".app", directoryHint: .isDirectory)
        #expect(try Action(preset: .openApp, target: app.path).execution() == .openApplication(app))
    }

    @Test func aWebsiteHostnameCanEndWithARootDotButCannotContainEmptyLabels() throws {
        for target in ["https://example..com/", "https://.example.com/", "https://example.com../"] {
            #expect(throws: (any Error).self) { try Action(preset: .openWebsite, target: target).execution() }
        }
        let qualified = "https://example.com./"
        #expect(try Action(preset: .openWebsite, target: qualified).execution() == .open(URL(string: qualified)!))
    }

    @Test func websiteHostEnforcesDNSLabelAndFullNameLengths() throws {
        let longestLabel = String(repeating: "a", count: 63)
        let prefix = Array(repeating: longestLabel, count: 3).joined(separator: ".")
        let longestName = prefix + "." + String(repeating: "b", count: 61)
        let overlongName = longestName + "b"
        let overlongLabel = longestLabel + "a.example"
        for host in [overlongLabel, overlongName, overlongName + "."] {
            #expect(throws: (any Error).self) {
                try Action(preset: .openWebsite, target: "https://\(host)/").execution()
            }
        }
        for host in [longestLabel + ".example", longestName, longestName + "."] {
            let target = "https://\(host)/"
            #expect(try Action(preset: .openWebsite, target: target).execution() == .open(URL(string: target)!))
        }
        let internationalLabel = String(repeating: "é", count: 57)
        let internationalName = prefix + "." + internationalLabel
        #expect(throws: (any Error).self) {
            try Action(preset: .openWebsite, target: "https://\(internationalName)/").execution()
        }
    }

    @Test func overviewPresetsUseSystemLauncher() throws {
        #expect(try Action(preset: .missionControl).execution() == .missionControl)
        #expect(try Action(preset: .appWindows).execution() == .appWindows)
    }

    @Test func customArrowShortcutsAndOtherPresetsStayKeyboardActions() throws {
        #expect(try Action(preset: .custom, shortcut: "Ctrl+Up, Ctrl+Down").execution()
                == .shortcuts([Shortcut(kVK_UpArrow, .control), Shortcut(kVK_DownArrow, .control)]))
        #expect(try Action(preset: .nextSpace).execution() == .shortcuts([Shortcut(kVK_RightArrow, .control)]))
        #expect(try Action(preset: .copy).execution() == .shortcuts([Shortcut(kVK_ANSI_C, .command)]))
    }
}
