import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem

public struct RecordedKey: Codable, Equatable {
    public enum Kind: String, Codable {
        case key, modifier, modifierChord, media
    }

    public struct ModifierChange: Codable, Equatable {
        public let code: UInt16
        public let pressed: Bool
        public let flags: UInt64
    }

    public static let limit = 16
    static let modifierChangeLimit = 32
    static let allowedFlags: CGEventFlags = [
        .maskControl, .maskAlternate, .maskShift, .maskCommand, .maskAlphaShift,
        .maskSecondaryFn, .maskNumericPad, .maskHelp
    ]

    public let kind: Kind
    public let code: UInt16
    public let flags: UInt64
    public let label: String
    public let modifierChanges: [ModifierChange]?

    public init(kind: Kind, code: UInt16, flags: UInt64, label: String, modifierChanges: [ModifierChange]? = nil) {
        self.kind = kind
        self.code = code
        self.flags = flags
        self.label = label
        self.modifierChanges = modifierChanges
    }

    public var displayName: String {
        let mods = CGEventFlags(rawValue: flags)
        let prefixes: [(CGEventFlags, String)] = [
            (.maskControl, "⌃"), (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")
        ]
        return prefixes.filter { mods.contains($0.0) }.map(\.1).joined() + label
    }

    public var isValid: Bool {
        guard flags & ~Self.allowedFlags.rawValue == 0, !label.isEmpty, label.utf8.count <= 80,
              !label.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return false
        }
        switch kind {
        case .key: return modifierChanges == nil
        case .modifier: return modifierChanges == nil && KeyModifier(code) != nil
        case .modifierChord: return Self.validModifierChanges(modifierChanges)
        case .media: return modifierChanges == nil && code <= 255
        }
    }

    private static func validModifierChanges(_ changes: [ModifierChange]?) -> Bool {
        guard let changes, (4...modifierChangeLimit).contains(changes.count) else { return false }
        var held: Set<UInt16> = []
        for change in changes {
            guard let modifier = KeyModifier(change.code), modifier.mask != .maskAlphaShift,
                  change.flags & ~KeyModifier.recordableFlags == 0,
                  modifier.isPressed(flags: change.flags) == change.pressed else { return false }
            if change.pressed {
                guard held.insert(change.code).inserted else { return false }
            } else {
                guard held.remove(change.code) != nil else { return false }
            }
        }
        return held.isEmpty
    }
}

public struct KeyModifier {
    static let recordableFlags = RecordedKey.allowedFlags.rawValue | UInt64(
        NX_DEVICELCTLKEYMASK | NX_DEVICERCTLKEYMASK | NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK |
        NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK | NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK
    )

    public let mask: CGEventFlags
    public let sidedMask: UInt64
    private let eitherSide: UInt64
    public let label: String

    public init?(_ code: UInt16) {
        let definition: (CGEventFlags, Int32, Int32, String)
        switch Int(code) {
        case kVK_Command: definition = (.maskCommand, NX_DEVICELCMDKEYMASK, NX_DEVICERCMDKEYMASK, "⌘")
        case kVK_RightCommand: definition = (.maskCommand, NX_DEVICERCMDKEYMASK, NX_DEVICELCMDKEYMASK, "Right ⌘")
        case kVK_Shift: definition = (.maskShift, NX_DEVICELSHIFTKEYMASK, NX_DEVICERSHIFTKEYMASK, "⇧")
        case kVK_RightShift: definition = (.maskShift, NX_DEVICERSHIFTKEYMASK, NX_DEVICELSHIFTKEYMASK, "Right ⇧")
        case kVK_Option: definition = (.maskAlternate, NX_DEVICELALTKEYMASK, NX_DEVICERALTKEYMASK, "⌥")
        case kVK_RightOption: definition = (.maskAlternate, NX_DEVICERALTKEYMASK, NX_DEVICELALTKEYMASK, "Right ⌥")
        case kVK_Control: definition = (.maskControl, NX_DEVICELCTLKEYMASK, NX_DEVICERCTLKEYMASK, "⌃")
        case kVK_RightControl: definition = (.maskControl, NX_DEVICERCTLKEYMASK, NX_DEVICELCTLKEYMASK, "Right ⌃")
        case kVK_Function: definition = (.maskSecondaryFn, 0, 0, "Fn")
        case kVK_CapsLock: definition = (.maskAlphaShift, 0, 0, "Caps Lock")
        default: return nil
        }
        mask = definition.0
        sidedMask = UInt64(definition.1)
        eitherSide = UInt64(definition.1 | definition.2)
        label = definition.3
    }

    public func isPressed(flags: UInt64) -> Bool {
        if flags & eitherSide != 0 {
            return flags & sidedMask != 0
        }
        return flags & mask.rawValue != 0
    }
}

public struct KeySequenceRecorder {
    public private(set) var keys: [RecordedKey] = []
    private var heldModifiers: Set<UInt16> = []
    private var pendingModifiers: [RecordedKey.ModifierChange] = []

    public init() {}

    public mutating func recordKey(_ code: UInt16, flags: UInt64, label: String, isRepeat: Bool) {
        guard !isRepeat else { return }
        cancelPendingModifiers()
        append(RecordedKey(kind: .key, code: code, flags: flags & RecordedKey.allowedFlags.rawValue, label: label))
    }

    public mutating func recordMedia(_ code: UInt16, flags: UInt64, label: String) {
        cancelPendingModifiers()
        append(RecordedKey(kind: .media, code: code, flags: flags & RecordedKey.allowedFlags.rawValue, label: label))
    }

    public mutating func changeModifier(_ code: UInt16, pressed: Bool, flags: UInt64) {
        guard let modifier = KeyModifier(code) else { return }
        if modifier.mask == .maskAlphaShift {
            append(RecordedKey(kind: .modifier, code: code,
                               flags: flags & RecordedKey.allowedFlags.rawValue & ~modifier.mask.rawValue,
                               label: modifier.label))
            return
        }
        if pressed {
            guard heldModifiers.insert(code).inserted else { return }
        } else {
            guard heldModifiers.remove(code) != nil else { return }
        }

        guard pendingModifiers.count < RecordedKey.modifierChangeLimit else {
            cancelPendingModifiers()
            return
        }
        pendingModifiers.append(.init(code: code, pressed: pressed, flags: flags & KeyModifier.recordableFlags))
        if heldModifiers.isEmpty {
            completeModifierGroup()
        }
    }

    public mutating func cancelPendingModifiers() {
        heldModifiers.removeAll()
        pendingModifiers.removeAll()
    }

    private mutating func completeModifierGroup() {
        defer { pendingModifiers.removeAll() }
        guard let first = pendingModifiers.first, let modifier = KeyModifier(first.code) else { return }
        if pendingModifiers.count == 2 {
            append(RecordedKey(kind: .modifier, code: first.code,
                               flags: first.flags & RecordedKey.allowedFlags.rawValue & ~modifier.mask.rawValue,
                               label: modifier.label))
        } else {
            let names = pendingModifiers.filter(\.pressed).compactMap { KeyModifier($0.code)?.label }
            let summary = names.joined(separator: " + ")
            append(RecordedKey(kind: .modifierChord, code: first.code, flags: 0,
                               label: summary.utf8.count <= 80 ? summary : "Modifier chord",
                               modifierChanges: pendingModifiers))
        }
    }

    private mutating func append(_ key: RecordedKey) {
        if keys.count < RecordedKey.limit, key.isValid {
            keys.append(key)
        }
    }
}
