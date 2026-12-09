import Carbon.HIToolbox
import Testing
@testable import MacWheelsCore

struct ActionExecutionTests {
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
