import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem

public enum Preset: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, custom
    case missionControl, appWindows, showDesktop, previousSpace, nextSpace
    case cycleWindow, minimizeWindow, hideApp, closeWindow, fullScreen
    case back, forward, newTab, closeTab, reopenTab, nextTab, previousTab, reloadPage, addressBar
    case copy, cut, paste, undo, redo, selectAll, find, pasteAndMatchStyle
    case volumeUp, volumeDown, mute, playPause, nextTrack, previousTrack
    case leftClick, middleClick, rightClick, doubleClick, scrollUp, scrollDown, scrollLeft, scrollRight
    case openFinder, openApp, openFile, openWebsite, screenshot, screenshotTools

    public enum Category: String, CaseIterable, Identifiable {
        case general = "General"
        case windows = "Windows and Desktop"
        case browser = "Browser"
        case editing = "Editing"
        case media = "Sound and Media"
        case mouse = "Mouse"
        case open = "Open and Capture"

        public var id: Self { self }
    }

    public var id: Self { self }
    public var label: String { definition.label }
    public var category: Category { definition.category }

    public static func matching(_ query: String) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return allCases.filter { preset in
            let definition = preset.definition
            let alias = preset == .appWindows ? " App Exposé" : ""
            let searchText = "\(definition.label) \(definition.category.rawValue)\(alias)"
            return words.allSatisfy { searchText.localizedStandardContains(String($0)) }
        }
    }

    fileprivate enum Command {
        case builtIn(Action.Execution)
        case custom, application, file, website

        static func key(_ code: Int, _ modifiers: Shortcut.Modifiers) -> Self {
            .builtIn(.shortcuts([Shortcut(code, modifiers)]))
        }

        static func media(_ code: Int32) -> Self {
            .builtIn(.mediaKey(Int(code)))
        }
    }

    fileprivate var definition: (label: String, category: Category, command: Command) {
        switch self {
        case .none: ("Do nothing", .general, .builtIn(.shortcuts([])))
        case .custom: ("Custom shortcut", .general, .custom)

        case .missionControl: ("Mission Control", .windows, .builtIn(.missionControl))
        case .appWindows: ("Application Windows", .windows, .builtIn(.appWindows))
        case .showDesktop: ("Show Desktop", .windows, .builtIn(.showDesktop))
        case .previousSpace: ("Previous Space", .windows, .key(kVK_LeftArrow, .control))
        case .nextSpace: ("Next Space", .windows, .key(kVK_RightArrow, .control))
        case .cycleWindow: ("Cycle App Windows", .windows, .key(kVK_ANSI_Grave, .command))
        case .minimizeWindow: ("Minimize Window", .windows, .key(kVK_ANSI_M, .command))
        case .hideApp: ("Hide App", .windows, .key(kVK_ANSI_H, .command))
        case .closeWindow: ("Close Window", .windows, .builtIn(.closeWindow))
        case .fullScreen: ("Toggle Full Screen", .windows, .key(kVK_ANSI_F, [.control, .command]))

        case .back: ("Back", .browser, .key(kVK_ANSI_LeftBracket, .command))
        case .forward: ("Forward", .browser, .key(kVK_ANSI_RightBracket, .command))
        case .newTab: ("New Tab", .browser, .key(kVK_ANSI_T, .command))
        case .closeTab: ("Close Tab", .browser, .key(kVK_ANSI_W, .command))
        case .reopenTab: ("Reopen Closed Tab", .browser, .key(kVK_ANSI_T, [.command, .shift]))
        case .nextTab: ("Next Tab", .browser, .key(kVK_Tab, .control))
        case .previousTab: ("Previous Tab", .browser, .key(kVK_Tab, [.control, .shift]))
        case .reloadPage: ("Reload Page", .browser, .key(kVK_ANSI_R, .command))
        case .addressBar: ("Focus Address Bar", .browser, .key(kVK_ANSI_L, .command))

        case .copy: ("Copy", .editing, .key(kVK_ANSI_C, .command))
        case .cut: ("Cut", .editing, .key(kVK_ANSI_X, .command))
        case .paste: ("Paste", .editing, .key(kVK_ANSI_V, .command))
        case .undo: ("Undo", .editing, .key(kVK_ANSI_Z, .command))
        case .redo: ("Redo", .editing, .key(kVK_ANSI_Z, [.command, .shift]))
        case .selectAll: ("Select All", .editing, .key(kVK_ANSI_A, .command))
        case .find: ("Find", .editing, .key(kVK_ANSI_F, .command))
        case .pasteAndMatchStyle: ("Paste and Match Style", .editing, .key(kVK_ANSI_V, [.command, .option, .shift]))

        case .volumeUp: ("Volume Up", .media, .media(NX_KEYTYPE_SOUND_UP))
        case .volumeDown: ("Volume Down", .media, .media(NX_KEYTYPE_SOUND_DOWN))
        case .mute: ("Toggle Mute", .media, .media(NX_KEYTYPE_MUTE))
        case .playPause: ("Play / Pause", .media, .media(NX_KEYTYPE_PLAY))
        case .nextTrack: ("Next Track", .media, .media(NX_KEYTYPE_NEXT))
        case .previousTrack: ("Previous Track", .media, .media(NX_KEYTYPE_PREVIOUS))

        case .leftClick: ("Left Click", .mouse, .builtIn(.click(.left, count: 1)))
        case .middleClick: ("Middle Click", .mouse, .builtIn(.click(.center, count: 1)))
        case .rightClick: ("Right Click", .mouse, .builtIn(.click(.right, count: 1)))
        case .doubleClick: ("Double Click", .mouse, .builtIn(.click(.left, count: 2)))
        case .scrollUp: ("Scroll Up", .mouse, .builtIn(.scroll(vertical: 3, horizontal: 0)))
        case .scrollDown: ("Scroll Down", .mouse, .builtIn(.scroll(vertical: -3, horizontal: 0)))
        case .scrollLeft: ("Scroll Left", .mouse, .builtIn(.scroll(vertical: 0, horizontal: 3)))
        case .scrollRight: ("Scroll Right", .mouse, .builtIn(.scroll(vertical: 0, horizontal: -3)))

        case .openFinder: ("Open Finder", .open, .builtIn(.open(FileManager.default.homeDirectoryForCurrentUser)))
        case .openApp: ("Open App", .open, .application)
        case .openFile: ("Open File", .open, .file)
        case .openWebsite: ("Open Website", .open, .website)
        case .screenshot: ("Select screenshot area", .open, .key(kVK_ANSI_4, [.command, .shift]))
        case .screenshotTools: ("Open Screenshot Tools", .open, .builtIn(.openApplication(
            URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app", isDirectory: true)
        )))
        }
    }
}

public struct Action: Codable, Equatable {
    public enum Execution: Equatable {
        case missionControl, appWindows, showDesktop, closeWindow
        case shortcuts([Shortcut])
        case recordedKeys([RecordedKey])
        case mediaKey(Int)
        case click(CGMouseButton, count: Int)
        case scroll(vertical: Int32, horizontal: Int32)
        case open(URL), openApplication(URL)
    }

    public var preset: Preset
    public var shortcut: String
    public var target: String?
    public var recordedKeys: [RecordedKey]?
    public var customName: String?
    public var customIcon: String?
    public var appName: String?
    public var appIcon: String?

    public init(
        preset: Preset = .none, shortcut: String = "", target: String? = nil,
        recordedKeys: [RecordedKey]? = nil, customName: String? = nil, customIcon: String? = nil,
        appName: String? = nil, appIcon: String? = nil
    ) {
        self.preset = preset
        self.shortcut = shortcut
        self.target = target
        self.recordedKeys = recordedKeys
        self.customName = customName
        self.customIcon = customIcon
        self.appName = appName
        self.appIcon = appIcon
    }

    public var wheelLabel: String {
        switch preset {
        case .custom: displayText(customName) ?? preset.label
        case .openApp: displayText(appName) ?? defaultAppName ?? preset.label
        default: preset.label
        }
    }

    public var displayIconOverride: String? {
        switch preset {
        case .custom: displayText(customIcon)
        case .openApp: displayText(appIcon)
        default: nil
        }
    }

    public var applicationURL: URL? {
        guard preset == .openApp, let path = try? localPath(),
              (path as NSString).pathExtension.caseInsensitiveCompare("app") == .orderedSame else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private var defaultAppName: String? {
        guard let url = applicationURL else { return nil }
        let bundle = Bundle(url: url)
        return displayText(bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? displayText(bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? displayText(url.deletingPathExtension().lastPathComponent)
    }

    private func displayText(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private func validateAppearance(name: String?, icon: String?) throws {
        for (value, limit) in [(name, 192), (icon, 96)] {
            if let value, value.utf8.count > limit || value.unicodeScalars.contains(where: {
                $0.properties.generalCategory == .control
            }) {
                throw ValidationError.appearance
            }
        }
    }

    public func execution() throws -> Execution {
        switch preset.definition.command {
        case .builtIn(let execution):
            return execution
        case .custom:
            try validateAppearance(name: customName, icon: customIcon)
            if let recordedKeys {
                guard (1...RecordedKey.limit).contains(recordedKeys.count), recordedKeys.allSatisfy(\.isValid) else {
                    throw ValidationError.recordedKeys
                }
                return .recordedKeys(recordedKeys)
            }
            return .shortcuts(try Shortcut.parse(shortcut))
        case .application:
            try validateAppearance(name: appName, icon: appIcon)
            guard let applicationURL else { throw ValidationError.application }
            return .openApplication(applicationURL)
        case .file:
            return .open(URL(fileURLWithPath: try localPath()))
        case .website:
            guard let target, target.utf8.count <= 2048,
                  !target.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw ValidationError.website
            }
            let trimmed = target.trimmingCharacters(in: .whitespaces)
            guard !trimmed.contains(where: \.isWhitespace),
                  let components = URLComponents(string: trimmed),
                  let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = components.host, !host.isEmpty, components.user == nil, components.password == nil,
                  let url = components.url else {
                throw ValidationError.website
            }
            return .open(url)
        }
    }

    private func localPath() throws -> String {
        guard let target, target.hasPrefix("/"), target.utf8.count <= 4096,
              !target.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw preset == .openApp ? ValidationError.application : ValidationError.file
        }
        return target
    }

    private enum ValidationError: LocalizedError {
        case application, file, website, recordedKeys, appearance

        var errorDescription: String? {
            switch self {
            case .appearance: "Enter a shorter name or icon on a single line."
            case .recordedKeys: "Record between 1 and 16 valid keys."
            case .application: "Choose a macOS application."
            case .file: "Choose a local file."
            case .website: "Enter a complete website URL beginning with https:// or http://."
            }
        }
    }
}
