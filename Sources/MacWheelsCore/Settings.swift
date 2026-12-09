import Foundation

public enum SideButton: Int64, CaseIterable, Identifiable {
    case four = 3
    case five = 4

    public var id: Self { self }
    public var label: String { self == .four ? "Button 4" : "Button 5" }
}

public struct Wheel: Codable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var keyboardShortcut: WheelHotkey?
    public private(set) var actions: [WheelSlot: Action]

    public init(
        id: UUID = UUID(), name: String, keyboardShortcut: WheelHotkey? = nil, actions: [WheelSlot: Action] = [:]
    ) {
        self.id = id
        self.name = name
        self.keyboardShortcut = keyboardShortcut
        self.actions = actions
    }

    public var requiresKeyboardShortcut: Bool {
        id != Settings.defaultFourID && id != Settings.defaultFiveID
    }

    public subscript(slot: WheelSlot) -> Action {
        get { actions[slot] ?? Action() }
        set { actions[slot] = newValue.preset == .none ? nil : newValue }
    }
}

public enum SideButtonBinding: Equatable {
    case passThrough
    case runAction(Action)
    case openWheel(Wheel.ID)
}

public struct Settings: Codable, Equatable {
    static let defaultFourID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    static let defaultFiveID = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!

    public var wheels: [Wheel] = [
        Wheel(id: defaultFourID, name: "Windows & Spaces", actions: [
            .up: .init(preset: .missionControl), .upRight: .init(preset: .appWindows),
            .right: .init(preset: .nextSpace), .downRight: .init(preset: .minimizeWindow),
            .down: .init(preset: .showDesktop), .downLeft: .init(preset: .cycleWindow),
            .left: .init(preset: .previousSpace), .upLeft: .init(preset: .fullScreen)
        ]),
        Wheel(id: defaultFiveID, name: "Browser & Media", actions: [
            .up: .init(preset: .volumeUp), .upRight: .init(preset: .newTab),
            .right: .init(preset: .forward), .downRight: .init(preset: .nextTrack),
            .down: .init(preset: .volumeDown), .downLeft: .init(preset: .previousTrack),
            .left: .init(preset: .back), .upLeft: .init(preset: .playPause)
        ])
    ]
    private var buttonFourWheelID: UUID? = defaultFourID
    private var buttonFiveWheelID: UUID? = defaultFiveID
    private var buttonFourAction: Action?
    private var buttonFiveAction: Action?

    public init() {}

    public func wheelID(for button: SideButton) -> UUID? {
        button == .four ? buttonFourWheelID : buttonFiveWheelID
    }

    public func wheel(for button: SideButton) -> Wheel? {
        guard let id = wheelID(for: button) else { return nil }
        return wheels.first { $0.id == id }
    }

    public func binding(for button: SideButton) -> SideButtonBinding {
        if let action = button == .four ? buttonFourAction : buttonFiveAction { return .runAction(action) }
        if let id = wheelID(for: button) { return .openWheel(id) }
        return .passThrough
    }

    public func keyboardWheels() -> [WheelHotkey.Signature: Wheel] {
        Dictionary(wheels.compactMap { wheel in
            wheel.keyboardShortcut.map { ($0.signature, wheel) }
        }, uniquingKeysWith: { first, _ in first })
    }

    public mutating func assign(_ id: UUID?, to button: SideButton) {
        assign(id.map(SideButtonBinding.openWheel) ?? .passThrough, to: button)
    }

    public mutating func assign(_ binding: SideButtonBinding, to button: SideButton) {
        let wheelID: Wheel.ID?
        let action: Action?
        switch binding {
        case .passThrough: (wheelID, action) = (nil, nil)
        case .openWheel(let id): (wheelID, action) = (id, nil)
        case .runAction(let command): (wheelID, action) = (nil, command)
        }
        switch button {
        case .four:
            buttonFourWheelID = wheelID
            buttonFourAction = action
        case .five:
            buttonFiveWheelID = wheelID
            buttonFiveAction = action
        }
    }

    public mutating func removeWheel(_ id: UUID) {
        wheels.removeAll { $0.id == id }
        for button in SideButton.allCases where wheelID(for: button) == id {
            assign(nil, to: button)
        }
    }

    public func validate() throws {
        var ids: Set<UUID> = []
        var shortcuts: Set<WheelHotkey.Signature> = []

        for wheel in wheels {
            guard ids.insert(wheel.id).inserted else {
                throw InvalidSettings(message: "Each wheel must have a unique identifier.")
            }
            guard !wheel.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  wheel.name.utf8.count <= 192,
                  !wheel.name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
                throw InvalidSettings(message: "Enter a wheel name on a single line.")
            }

            if let shortcut = wheel.keyboardShortcut {
                guard shortcut.isValid else {
                    throw InvalidSettings(message: "\(wheel.name). Record a valid keyboard shortcut.")
                }
                guard shortcuts.insert(shortcut.signature).inserted else {
                    throw InvalidSettings(message: "\(wheel.name). \(shortcut.label) already opens another wheel.")
                }
            } else if wheel.requiresKeyboardShortcut {
                throw InvalidSettings(message: "\(wheel.name). Record a keyboard shortcut to open this wheel.")
            }

            for slot in WheelSlot.allCases {
                do {
                    _ = try wheel[slot].execution()
                } catch {
                    throw InvalidSettings(message: "\(wheel.name), \(slot.label). \(error.localizedDescription)")
                }
            }
        }

        for button in SideButton.allCases {
            switch binding(for: button) {
            case .openWheel(let id):
                guard ids.contains(id) else {
                    throw InvalidSettings(message: "\(button.label). Choose an existing wheel or Pass Through.")
                }
            case .runAction(let action):
                guard wheelID(for: button) == nil, action.preset != .none else {
                    throw InvalidSettings(message: "\(button.label). Choose an action in Run Action mode.")
                }
                do {
                    _ = try action.execution()
                } catch {
                    throw InvalidSettings(message: "\(button.label). \(error.localizedDescription)")
                }
            case .passThrough:
                break
            }
        }
    }

    private struct InvalidSettings: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}

public enum SettingsStore {
    private static let currentFile = "settings-v2.json"
    private static let legacyFile = "settings-v1.json"

    public static func load(from directory: URL) throws -> Settings {
        let decoder = JSONDecoder()
        let settings: Settings
        if let data = try read(directory.appending(path: currentFile)) {
            settings = try decoder.decode(Settings.self, from: data)
        } else if let data = try read(directory.appending(path: legacyFile)) {
            settings = try decoder.decode(LegacySettings.self, from: data).migrated()
        } else {
            settings = Settings()
        }
        try settings.validate()
        return settings
    }

    public static func save(_ settings: Settings, to directory: URL) throws {
        try settings.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: currentFile), options: .atomic)
    }

    private static func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private struct LegacySettings: Decodable {
        struct Binding: Decodable {
            let enabled: Bool
            let keyboardShortcut: WheelHotkey?
            let actions: [WheelSlot: Action]
        }

        let buttonFour: Binding
        let buttonFive: Binding

        func migrated() -> Settings {
            var result = Settings()
            for (index, pair) in [(SideButton.four, buttonFour), (.five, buttonFive)].enumerated() {
                let (button, binding) = pair
                let original = result.wheels[index]
                result.wheels[index] = Wheel(
                    id: original.id, name: original.name, keyboardShortcut: binding.keyboardShortcut, actions: binding.actions
                )
                if !binding.enabled {
                    result.assign(nil, to: button)
                }
            }
            return result
        }
    }
}
