import Darwin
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
        try validate(allowInvalidWebsiteTarget: false)
    }

    fileprivate func validate(allowInvalidWebsiteTarget: Bool) throws {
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
                    _ = try wheel[slot].execution(allowInvalidWebsiteTarget: allowInvalidWebsiteTarget)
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
                    _ = try action.execution(allowInvalidWebsiteTarget: allowInvalidWebsiteTarget)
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

    package struct Location {
        package let directory: URL
        package let lockIdentity: String
        private let linkedFile: URL?
        private let linkedDirectoryIdentity: DirectoryIdentity?
        private var anchor: URL
        private var identity: DirectoryIdentity
        private var loadedSource: Source?

        package init(_ requestedDirectory: URL) throws {
            directory = try SettingsStore.resolvedDirectory(requestedDirectory)
            linkedFile = try SettingsStore.linkedFile(in: directory)
            if let linkedFile {
                let targetDirectory = linkedFile.deletingLastPathComponent()
                guard let identity = try DirectoryIdentity.read(targetDirectory) else {
                    throw UnavailableDirectory()
                }
                linkedDirectoryIdentity = identity
                lockIdentity = SettingsStore.lockIdentity(for: linkedFile, in: targetDirectory)
            } else {
                linkedDirectoryIdentity = nil
                lockIdentity = directory.path
            }
            var existing = directory
            while true {
                if let identity = try DirectoryIdentity.read(existing) {
                    self.anchor = existing
                    self.identity = identity
                    return
                }
                guard existing.path != "/" else { throw UnavailableDirectory() }
                existing.deleteLastPathComponent()
            }
        }

        package mutating func load() throws -> Settings {
            try checkDirectory()
            if anchor != directory, let existing = try DirectoryIdentity.read(directory) {
                anchor = directory
                identity = existing
            }
            let source: Source
            if let linkedFile {
                guard let data = try SettingsStore.read(linkedFile) else { throw UnavailableDirectory() }
                source = .current(data)
            } else {
                source = try SettingsStore.source { try SettingsStore.read(directory.appending(path: $0)) }
            }
            let settings = try source.settings()
            try checkDirectory()
            loadedSource = source
            return settings
        }

        package mutating func save(_ settings: Settings) throws {
            try checkDirectory()
            let data = try SettingsStore.encode(settings)
            let fd = try openDirectoryForSaving()
            defer { close(fd) }
            if linkedFile == nil {
                identity = try DirectoryIdentity.read(fd)
                anchor = directory
            }
            try checkDirectory()
            let name = linkedFile?.lastPathComponent ?? SettingsStore.currentFile
            let expected = try loadedSource ?? sourceForSaving(in: fd)

            let temporary = ".MacWheels.\(UUID().uuidString).tmp"
            var previous = stat()
            let existing = fstatat(fd, name, &previous, AT_SYMLINK_NOFOLLOW) == 0
            if !existing, errno != ENOENT { throw SettingsStore.posixError() }
            let preservePermissions = existing && previous.st_mode & S_IFMT == S_IFREG
            let tempFD = openat(fd, temporary, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, preservePermissions ? 0o600 : 0o666)
            guard tempFD >= 0 else { throw SettingsStore.posixError() }
            defer { unlinkat(fd, temporary, 0) }
            let file = FileHandle(fileDescriptor: tempFD, closeOnDealloc: true)
            try file.write(contentsOf: data)
            if preservePermissions {
                let sourceFD = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard sourceFD >= 0 else { throw SettingsStore.posixError() }
                defer { close(sourceFD) }
                var source = stat()
                guard fstat(sourceFD, &source) == 0 else { throw SettingsStore.posixError() }
                guard source.st_dev == previous.st_dev, source.st_ino == previous.st_ino else { throw SaveConflict() }
                var destination = stat()
                guard fstat(tempFD, &destination) == 0 else { throw SettingsStore.posixError() }
                if destination.st_gid != source.st_gid, fchown(tempFD, uid_t.max, source.st_gid) != 0 {
                    throw SettingsStore.posixError()
                }
                guard fchmod(tempFD, previous.st_mode & 0o777) == 0,
                      fcopyfile(sourceFD, tempFD, nil, UInt32(COPYFILE_XATTR | COPYFILE_ACL)) == 0 else {
                    throw SettingsStore.posixError()
                }
            }
            try file.close()
            try checkDirectory()
            guard try sourceForSaving(in: fd) == expected else {
                throw SaveConflict()
            }
            if case .current = expected {
                guard renameat(fd, temporary, fd, name) == 0 else { throw SettingsStore.posixError() }
            } else if renameatx_np(fd, temporary, fd, name, UInt32(RENAME_EXCL)) != 0 {
                if errno == EEXIST { throw SaveConflict() }
                throw SettingsStore.posixError()
            }
            loadedSource = .current(data)
            try checkDirectory()
        }

        private func sourceForSaving(in fd: Int32) throws -> Source {
            if let linkedFile {
                guard let data = try SettingsStore.read(linkedFile.lastPathComponent, in: fd) else {
                    throw SaveConflict()
                }
                return .current(data)
            }
            return try SettingsStore.source { try SettingsStore.read($0, in: fd) }
        }

        private func openDirectoryForSaving() throws -> Int32 {
            let options = O_SEARCH | O_NOFOLLOW | O_CLOEXEC
            if let linkedFile, let linkedDirectoryIdentity {
                let fd = open(linkedFile.deletingLastPathComponent().path, options)
                guard fd >= 0 else { throw SettingsStore.posixError() }
                do {
                    guard try DirectoryIdentity.read(fd) == linkedDirectoryIdentity else { throw UnavailableDirectory() }
                    return fd
                } catch {
                    close(fd)
                    throw error
                }
            }
            var fd = open(anchor.path, options)
            guard fd >= 0 else { throw SettingsStore.posixError() }
            do {
                guard try DirectoryIdentity.read(fd) == identity else { throw UnavailableDirectory() }
                for component in directory.pathComponents.dropFirst(anchor.pathComponents.count) {
                    guard mkdirat(fd, component, 0o777) == 0 || errno == EEXIST else {
                        throw SettingsStore.posixError()
                    }
                    let child = openat(fd, component, options)
                    guard child >= 0 else { throw SettingsStore.posixError() }
                    close(fd)
                    fd = child
                }
                return fd
            } catch {
                close(fd)
                throw error
            }
        }

        private func checkDirectory() throws {
            guard let actual = try? DirectoryIdentity.read(anchor), identity == actual,
                  let resolved = try? SettingsStore.resolvedDirectory(directory), resolved.path == directory.path,
                  try SettingsStore.linkedFile(in: directory) == linkedFile else {
                throw UnavailableDirectory()
            }
            if let linkedFile {
                guard let actual = try DirectoryIdentity.read(linkedFile.deletingLastPathComponent()),
                      actual == linkedDirectoryIdentity else { throw UnavailableDirectory() }
            }
        }
    }

    private static func lockIdentity(for file: URL, in directory: URL) -> String {
        // Use the resolved filename so adding another symlink cannot change its lock.
        let name = file.lastPathComponent
        if name == currentFile { return directory.path }
        if name.caseInsensitiveCompare(currentFile) == .orderedSame {
            let volume = try? directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            if volume?.volumeSupportsCaseSensitiveNames == false { return directory.path }
        }
        return file.path
    }

    private static func linkedFile(in directory: URL) throws -> URL? {
        let path = directory.appending(path: currentFile).path
        var entry = stat()
        guard lstat(path, &entry) == 0 else {
            if errno == ENOENT { return nil }
            throw posixError()
        }
        guard entry.st_mode & S_IFMT == S_IFLNK else { return nil }
        guard let target = realpath(path, nil) else {
            if errno == ENOENT { return nil }
            throw posixError()
        }
        defer { free(target) }
        guard stat(target, &entry) == 0 else { throw posixError() }
        guard entry.st_mode & S_IFMT == S_IFREG else { throw UnavailableDirectory() }
        return URL(filePath: String(cString: target), directoryHint: .notDirectory)
    }

    private struct DirectoryIdentity: Equatable {
        let device: dev_t
        let inode: ino_t

        static func read(_ directory: URL) throws -> Self? {
            var entry = stat()
            if lstat(directory.path, &entry) != 0 {
                let errorCode = errno
                if errorCode == ENOENT { return nil }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errorCode))
            }
            guard entry.st_mode & S_IFMT == S_IFDIR else { throw UnavailableDirectory() }
            return Self(device: entry.st_dev, inode: entry.st_ino)
        }

        static func read(_ fd: Int32) throws -> Self {
            var entry = stat()
            guard fstat(fd, &entry) == 0 else { throw SettingsStore.posixError() }
            return Self(device: entry.st_dev, inode: entry.st_ino)
        }
    }

    private static func posixError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    private struct UnavailableDirectory: LocalizedError {
        var errorDescription: String? {
            "The settings file or folder is unavailable or has changed. Restore its location, then reopen MacWheels if needed."
        }
    }

    package struct SaveConflict: LocalizedError {
        package var errorDescription: String? {
            "Settings on disk changed since they were loaded. Your unsaved edits are still here. Reload Settings to use the file on disk."
        }
    }

    package static func resolvedDirectory(_ directory: URL) throws -> URL {
        if let resolved = realpath(directory.path, nil) {
            defer { free(resolved) }
            var entry = stat()
            guard stat(resolved, &entry) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            guard entry.st_mode & S_IFMT == S_IFDIR else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR))
            }
            return URL(filePath: String(cString: resolved), directoryHint: .isDirectory)
        }
        let resolutionError = errno
        guard resolutionError == ENOENT, directory.path != "/" else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(resolutionError))
        }
        // A new profile may lack these folders. A dangling link already exists and cannot be used as a lock identity.
        var entry = stat()
        guard lstat(directory.path, &entry) == -1, errno == ENOENT else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))
        }
        return try resolvedDirectory(directory.deletingLastPathComponent())
            .appending(path: directory.lastPathComponent, directoryHint: .isDirectory)
    }

    public static func load(from directory: URL) throws -> Settings {
        try source { try read(directory.appending(path: $0)) }.settings()
    }

    private enum Source: Equatable {
        case current(Data), legacy(Data), missing

        func settings() throws -> Settings {
            let decoder = JSONDecoder()
            let settings: Settings
            switch self {
            case .current(let data): settings = try decoder.decode(Settings.self, from: data)
            case .legacy(let data): settings = try decoder.decode(LegacySettings.self, from: data).migrated()
            case .missing: settings = Settings()
            }
            // Keep previously saved website targets editable so they can be corrected in Settings.
            try settings.validate(allowInvalidWebsiteTarget: true)
            return settings
        }
    }

    private static func source(_ read: (String) throws -> Data?) throws -> Source {
        if let data = try read(currentFile) { return .current(data) }
        if let data = try read(legacyFile) { return .legacy(data) }
        return .missing
    }

    public static func save(_ settings: Settings, to directory: URL) throws {
        let data = try encode(settings)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(data, to: directory)
    }

    private static func encode(_ settings: Settings) throws -> Data {
        try settings.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(settings)
    }

    private static func write(_ data: Data, to directory: URL) throws {
        try data.write(to: directory.appending(path: currentFile), options: .atomic)
    }

    private static func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A dangling link is distinct from an absent settings file.
            var entry = stat()
            guard lstat(url.path, &entry) == -1, errno == ENOENT else { throw error }
            return nil
        }
    }

    private static func read(_ name: String, in directoryFD: Int32) throws -> Data? {
        let fd = openat(directoryFD, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            guard errno == ENOENT else { throw posixError() }
            var entry = stat()
            if fstatat(directoryFD, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 { throw SaveConflict() }
            guard errno == ENOENT else { throw posixError() }
            return nil
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var entry = stat()
        guard fstat(fd, &entry) == 0 else { throw posixError() }
        guard entry.st_mode & S_IFMT == S_IFREG else { throw SaveConflict() }
        return try file.readToEnd() ?? Data()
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
