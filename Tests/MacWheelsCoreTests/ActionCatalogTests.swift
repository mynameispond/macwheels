import Carbon.HIToolbox
import Foundation
import IOKit.hidsystem
import Testing
@testable import MacWheelsCore

struct ActionCatalogTests {
    @Test func searchFindsPunctuationInsensitiveNamesAndCategories() {
        #expect(Preset.matching("play pause") == [.playPause])
        #expect(Set(Preset.matching("tab")) == [.newTab, .closeTab, .reopenTab, .nextTab, .previousTab])
        #expect(Set(Preset.matching("mouse")) == [
            .leftClick, .middleClick, .rightClick, .doubleClick, .scrollUp, .scrollDown, .scrollLeft, .scrollRight
        ])
        #expect(Preset.matching("  ").count == 49)
        #expect(Preset.matching("unrelated").isEmpty)
    }

    @Test func eachPresetHasExecutableConfiguration() throws {
        for preset in Preset.allCases {
            let target: String?
            switch preset {
            case .openApp: target = "/Applications/Safari.app"
            case .openFile: target = "/Users/Shared/MacWheels test.txt"
            case .openWebsite: target = "https://example.com"
            default: target = nil
            }
            _ = try Action(preset: preset, shortcut: "Cmd+K", target: target).execution()
        }
    }

    @Test func applicationWindowsUsesTheMacOSLabelAndKeepsTheExposeSearchAlias() throws {
        #expect(Preset.appWindows.label == "Application Windows")
        #expect(Preset.matching("Application Windows") == [.appWindows])
        #expect(Preset.matching("App Expose") == [.appWindows])
        #expect(try Action(preset: .appWindows).execution() == .appWindows)
    }

    @Test func catalogRoutesWindowKeyboardMediaAndMouseActions() throws {
        #expect(try Action(preset: .showDesktop).execution() == .showDesktop)
        #expect(try Action(preset: .closeWindow).execution() == .closeWindow)
        #expect(try Action(preset: .newTab).execution() == .shortcuts([Shortcut(kVK_ANSI_T, .command)]))
        #expect(try Action(preset: .undo).execution() == .shortcuts([Shortcut(kVK_ANSI_Z, .command)]))
        #expect(try Action(preset: .playPause).execution() == .mediaKey(Int(NX_KEYTYPE_PLAY)))
        #expect(try Action(preset: .doubleClick).execution() == .click(.left, count: 2))
        #expect(try Action(preset: .scrollDown).execution() == .scroll(vertical: -3, horizontal: 0))
        #expect(try Action(preset: .scrollRight).execution() == .scroll(vertical: 0, horizontal: -3))
    }

    @Test(arguments: ["file:///tmp/test", "javascript:alert(1)", "/relative", "https:///no-host",
                      "https://user:pass@example.com", "https://example.com/a b", "https://example.com/\n",
                      "https://127.0.0.1:65536/", "https://example.com:999999999999999999999999/",
                      "https://[invalid]/", "https://127.0.0.999/", "https://example.com%3A65536/",
                      "https://foo%2Fbar/", "https://good.example%00.bad.example/", "https://example.123/",
                      "https://%5B%3A%3A1%5D/", "https://foo%EF%BC%8Fbar/", "https://%C2%A0a.example/",
                      "https://4294967296/", "https://0x10000000000000000/", "https://1.16777216/",
                      "https://127.0.0.%EF%BC%99%EF%BC%99%EF%BC%99/"])
    func rejectsInvalidWebsite(_ website: String) {
        #expect(throws: (any Error).self) { try Action(preset: .openWebsite, target: website).execution() }
    }

    @Test func acceptsExplicitWebsitePortsAtTheBoundaries() throws {
        for target in ["http://example.com:0/", "https://[::1]:65535/"] {
            #expect(try Action(preset: .openWebsite, target: target).execution() == .open(URL(string: target)!))
        }
    }

    @Test(arguments: ["https://localhost:8080/", "https://127.0.0.1/", "https://0177.1/", "https://0x/",
                      "https://[::ffff:192.0.2.1]:8443/", "https://faß.de/", "https://%C3%A9.example/",
                      "https://4294967295/", "https://1.16777215/"])
    func acceptsLocalIPAddressAndInternationalWebsiteHosts(_ target: String) throws {
        #expect(try Action(preset: .openWebsite, target: target).execution() == .open(URL(string: target)!))
    }

    @Test func checksLocalPathAndApplicationExtension() throws {
        #expect(throws: (any Error).self) { try Action(preset: .openFile, target: "my-file.txt").execution() }
        #expect(throws: (any Error).self) { try Action(preset: .openApp, target: "/Applications/not-an-app.txt").execution() }
        #expect(throws: (any Error).self) { try Action(preset: .openFile).execution() }
        #expect(try Action(preset: .openApp, target: "/Applications/Example.app").execution()
                == .openApplication(URL(fileURLWithPath: "/Applications/Example.app", isDirectory: true)))
        #expect(try Action(preset: .openWebsite, target: " https://example.com/path ").execution()
                == .open(URL(string: "https://example.com/path")!))
    }

    @Test func actionDecodesWithoutAnOptionalTarget() throws {
        let data = Data(#"{"preset":"missionControl","shortcut":""}"#.utf8)
        let action = try JSONDecoder().decode(Action.self, from: data)
        #expect(action.target == nil)
        #expect(try action.execution() == .missionControl)
    }

    @Test func openAppUsesTheSelectedAppsNameEvenWhenAnOldShortcutNameWasSaved() throws {
        let data = Data(#"{"preset":"openApp","shortcut":"","target":"/Applications/Example App.app","customName":"Old shortcut","customIcon":"📌"}"#.utf8)
        let action = try JSONDecoder().decode(Action.self, from: data)

        #expect(action.wheelLabel == "Example App")
        #expect(action.displayIconOverride == nil)
        #expect(try action.execution() == .openApplication(URL(fileURLWithPath: "/Applications/Example App.app", isDirectory: true)))
        #expect(Action(preset: .openApp).wheelLabel == "Open App")
    }

    @Test func openAppNameAndIconCanBeOverriddenSeparately() throws {
        let path = "/Applications/Example.app"
        let named = Action(preset: .openApp, target: path, appName: " เปิดเว็บ ", appIcon: " ")
        #expect(named.wheelLabel == "เปิดเว็บ")
        #expect(named.displayIconOverride == nil)

        let withIcon = Action(preset: .openApp, target: path, appName: " ", appIcon: " globe ")
        #expect(withIcon.wheelLabel == "Example")
        #expect(withIcon.displayIconOverride == "globe")
        #expect(try JSONDecoder().decode(Action.self, from: JSONEncoder().encode(withIcon)) == withIcon)
        #expect(try named.execution() == withIcon.execution())
    }

    @Test func openAppValidatesAppearanceAndIgnoresItForOtherBuiltInActions() {
        let path = "/Applications/Example.app"
        #expect(throws: (any Error).self) {
            try Action(preset: .openApp, target: path, appName: "Two\nlines").execution()
        }
        #expect(throws: (any Error).self) {
            try Action(preset: .openApp, target: path, appIcon: String(repeating: "a", count: 97)).execution()
        }
        let copy = Action(preset: .copy, appName: "Other", appIcon: "📌")
        #expect(copy.wheelLabel == "Copy")
        #expect(copy.displayIconOverride == nil)
    }
}
