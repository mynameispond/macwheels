import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem

public struct RecordedKey: Codable, Equatable {
    public enum Kind: String, Codable {
        case key, modifier, modifierChord, media
    }

    public struct ChordEvent: Codable, Equatable {
        public let code: UInt16
        public let pressed: Bool
        public let flags: UInt64
        let inputKind: Kind?
        let label: String?
        let splitBoundary: Bool?

        init(
            code: UInt16, pressed: Bool, flags: UInt64, inputKind: Kind? = nil, label: String? = nil,
            splitBoundary: Bool? = nil
        ) {
            self.code = code
            self.pressed = pressed
            self.flags = flags
            self.inputKind = inputKind
            self.label = label
            self.splitBoundary = splitBoundary
        }

        package var recordedInput: RecordedKey? {
            guard let inputKind, let label, pressed else { return nil }
            guard inputKind == .media || (inputKind == .key && KeyModifier(code) == nil) else { return nil }
            return RecordedKey(kind: inputKind, code: code, flags: flags, label: label)
        }
    }

    public typealias ModifierChange = ChordEvent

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
    fileprivate var followingModifierReleases: [ChordEvent]?
    var stepCount: Int { 1 + (modifierChanges?.filter { $0.inputKind != nil }.count ?? 0) }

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
        return prefixes.filter { mods.contains($0.0) }.map(\.1).joined() + functionPrefix + label
    }

    fileprivate var functionPrefix: String {
        if kind == .modifierChord {
            guard modifierChanges?.contains(where: {
                $0.inputKind == nil && CGEventFlags(rawValue: $0.flags).contains(.maskSecondaryFn)
            }) == true else { return "" }
            let names = label.components(separatedBy: " + ")
            return names.contains { $0 == "Fn" || $0.hasPrefix("Fn+") } ? "" : "Fn + "
        }
        guard CGEventFlags(rawValue: flags).contains(.maskSecondaryFn) else { return "" }
        switch kind {
        case .key where !KeyModifier.functionFlagIsIntrinsic(for: code),
             .modifier where Int(code) != kVK_Function:
            return "Fn+"
        default:
            return ""
        }
    }

    public var isValid: Bool {
        guard flags & ~Self.allowedFlags.rawValue == 0, !label.isEmpty, label.utf8.count <= 80,
              !label.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return false
        }
        if let followingModifierReleases {
            let isSplitInput = kind == .key || kind == .media || (kind == .modifier && Int(code) == kVK_CapsLock)
            let codes = Set(followingModifierReleases.map(\.code))
            guard isSplitInput, !codes.isEmpty, codes.count == followingModifierReleases.count,
                  followingModifierReleases.allSatisfy({ change in
                      guard let modifier = KeyModifier(change.code) else { return false }
                      return !change.pressed && change.inputKind == nil && change.label == nil &&
                          change.splitBoundary == nil && modifier.mask != .maskAlphaShift &&
                          change.flags & ~KeyModifier.recordableFlags == 0 && !modifier.isPressed(flags: change.flags)
                  }) else { return false }
        }
        switch kind {
        case .key: return modifierChanges == nil
        case .modifier: return modifierChanges == nil && KeyModifier(code) != nil
        case .modifierChord: return Self.validModifierChanges(modifierChanges)
        case .media: return modifierChanges == nil && code <= 255
        }
    }

    package static func modifierChangesForReplay(_ keys: [RecordedKey]) -> [[ChordEvent]] {
        var groups = keys.map { $0.modifierChanges ?? [] }
        var starts = Array(repeating: 0, count: keys.count)
        var ends = starts
        var previous: Int?
        for (index, key) in keys.enumerated() {
            let changes = groups[index]
            let released = previous.map { index in
                groups[index].reversed().prefix { $0.splitBoundary == true && !$0.pressed }.map(\.code)
            } ?? []
            guard !changes.isEmpty else {
                if let previousIndex = previous, let releases = key.followingModifierReleases,
                   Set(released) == Set(releases.map(\.code)) {
                    ends[previousIndex] = released.count
                    groups[index] = releases
                    previous = nil
                } else if key.kind == .modifier && Int(key.code) != kVK_CapsLock {
                    previous = nil
                }
                continue
            }
            if let previous {
                // Each stored chord is balanced. Remove only the matching ends of a split.
                let pressed = changes.prefix { $0.splitBoundary == true && $0.pressed }
                if released == pressed.map(\.code) {
                    ends[previous] = released.count
                    starts[index] = pressed.count
                }
            }
            previous = index
        }
        return groups.enumerated().map { index, changes in
            Array(changes.dropFirst(starts[index]).dropLast(ends[index]))
        }
    }

    private static func validModifierChanges(_ changes: [ModifierChange]?) -> Bool {
        guard let changes, (3...modifierChangeLimit).contains(changes.count) else { return false }
        var held: Set<UInt16> = []
        var hasCapsLock = false
        var hasInput = false
        for change in changes {
            if change.inputKind != nil {
                guard !held.isEmpty, change.recordedInput?.isValid == true, change.splitBoundary == nil else {
                    return false
                }
                hasInput = true
                continue
            }
            guard change.label == nil, let modifier = KeyModifier(change.code),
                  change.flags & ~KeyModifier.recordableFlags == 0,
                  modifier.isPressed(flags: change.flags) == change.pressed else { return false }
            if modifier.mask == .maskAlphaShift {
                guard !held.isEmpty, change.splitBoundary == nil else { return false }
                hasCapsLock = true
                continue
            }
            if change.pressed {
                guard held.insert(change.code).inserted else { return false }
            } else {
                guard held.remove(change.code) != nil else { return false }
            }
        }
        return held.isEmpty && (!hasInput || hasCapsLock || hasReleaseBeforeInput(changes))
    }

    fileprivate static func hasReleaseBeforeInput(_ changes: [ChordEvent]) -> Bool {
        guard let release = changes.firstIndex(where: { $0.inputKind == nil && !$0.pressed }) else { return false }
        return changes[release...].contains { $0.inputKind != nil }
    }
}

public struct KeyModifier {
    // macOS can include the Fn flag on these keys even without a physical Fn press.
    private static let keysWithIntrinsicFunctionFlag: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        kVK_Help, kVK_ForwardDelete, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
        kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow
    ]

    static func functionFlagIsIntrinsic(for code: UInt16) -> Bool {
        keysWithIntrinsicFunctionFlag.contains(Int(code))
    }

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
    private var completedKeys: [RecordedKey] = []
    private var heldModifiers: Set<UInt16> = []
    private var pendingChanges: [RecordedKey.ChordEvent] = []
    private var carriedPressCount = 0
    private var splitInputIndex: Int?
    private var remainingSteps: Int { RecordedKey.limit - completedKeys.reduce(0) { $0 + $1.stepCount } }
    private var hasCapsLock: Bool {
        pendingChanges.contains { $0.inputKind == nil && Int($0.code) == kVK_CapsLock }
    }
    private var keepsTypedEventsTogether: Bool {
        hasCapsLock || RecordedKey.hasReleaseBeforeInput(pendingChanges)
    }
    private var hasModifierRelease: Bool {
        pendingChanges.contains { $0.inputKind == nil && !$0.pressed }
    }
    private var inputCount: Int { pendingChanges.filter { $0.inputKind != nil }.count }

    public init() {}

    public var keys: [RecordedKey] {
        var preview = self
        return preview.finish()
    }

    public mutating func finish() -> [RecordedKey] {
        if keepsTypedEventsTogether || carriedPressCount > 0 || (inputCount == 0 && hasModifierRelease) {
            finishHeldModifiers()
        }
        cancelPendingModifiers()
        return completedKeys
    }

    package mutating func finishConfirmingWithControl() -> [RecordedKey] {
        let left = UInt16(kVK_Control)
        let right = UInt16(kVK_RightControl)
        var unusedControls = heldModifiers.intersection([left, right])
        // Preserve Control presses already used by a recorded key or modifier gesture.
        for (index, change) in Array(pendingChanges.enumerated()).reversed() {
            if change.inputKind != nil || Int(change.code) == kVK_CapsLock { break }
            guard change.pressed else { continue }
            guard unusedControls.remove(change.code) != nil, change.splitBoundary != true,
                  let modifier = KeyModifier(change.code) else { break }

            heldModifiers.remove(change.code)
            let otherSide = change.code == left ? right : left
            let otherSideMask = KeyModifier(otherSide)?.sidedMask ?? 0
            var otherSideHeld = pendingChanges[..<index].last(where: { $0.code == otherSide && $0.inputKind == nil })?.pressed
                ?? (change.flags & otherSideMask != 0)
            pendingChanges.remove(at: index)
            for i in index..<pendingChanges.count {
                let event = pendingChanges[i]
                if event.code == otherSide { otherSideHeld = event.pressed }
                let clear = otherSideHeld ? modifier.sidedMask : modifier.sidedMask | modifier.mask.rawValue
                pendingChanges[i] = .init(code: event.code, pressed: event.pressed, flags: event.flags & ~clear,
                                          splitBoundary: event.splitBoundary)
            }
        }
        if heldModifiers.isEmpty && !pendingChanges.isEmpty { completeModifierGroup() }
        return finish()
    }

    private static func heldPresses(in changes: [RecordedKey.ChordEvent], holding heldModifiers: Set<UInt16>) -> [UInt16] {
        var remaining = heldModifiers
        return changes.reversed().compactMap { change in
            guard change.inputKind == nil, change.pressed, remaining.remove(change.code) != nil else { return nil }
            return change.code
        }.reversed()
    }

    private mutating func finishHeldModifiers(atSplit: Bool = false) {
        for change in Self.modifierReleases(after: pendingChanges, holding: heldModifiers) {
            changeModifier(.init(code: change.code, pressed: false, flags: change.flags,
                                 splitBoundary: atSplit ? true : nil))
        }
    }

    private static func modifierReleases(
        after changes: [RecordedKey.ChordEvent], holding heldModifiers: Set<UInt16>
    ) -> [RecordedKey.ChordEvent] {
        guard let lastChange = changes.last(where: { $0.inputKind == nil }) else { return [] }
        var flags = lastChange.flags
        var remaining = heldModifiers
        return heldPresses(in: changes, holding: heldModifiers).reversed().compactMap { code in
            guard let modifier = KeyModifier(code) else { return nil }
            remaining.remove(code)
            let otherSides = remaining.compactMap(KeyModifier.init).filter { $0.mask == modifier.mask }
            flags &= ~modifier.sidedMask
            if otherSides.isEmpty {
                flags &= ~modifier.mask.rawValue
            } else {
                for other in otherSides { flags |= other.sidedMask }
            }
            return RecordedKey.ChordEvent(code: code, pressed: false, flags: flags)
        }
    }

    private mutating func continueHeldModifiers(flags heldFlags: UInt64) {
        let held = Self.heldPresses(in: pendingChanges, holding: heldModifiers)
            .compactMap { code in KeyModifier(code).map { (code, $0) } }
        finishHeldModifiers(atSplit: true)
        var flags = heldFlags
        for (_, modifier) in held {
            flags &= ~(modifier.mask.rawValue | modifier.sidedMask)
        }
        // Begin a new balanced chord for keys still held across the split.
        for (code, modifier) in held {
            flags |= modifier.mask.rawValue | (heldFlags & modifier.sidedMask)
            changeModifier(.init(code: code, pressed: true, flags: flags, splitBoundary: true))
        }
        carriedPressCount = held.count
    }

    public mutating func recordKey(_ code: UInt16, flags: UInt64, label: String, isRepeat: Bool) {
        guard !isRepeat else { return }
        recordInput(RecordedKey(kind: .key, code: code, flags: flags & RecordedKey.allowedFlags.rawValue, label: label))
    }

    public mutating func recordMedia(_ code: UInt16, flags: UInt64, label: String) {
        recordInput(RecordedKey(kind: .media, code: code, flags: flags & RecordedKey.allowedFlags.rawValue, label: label))
    }

    private mutating func recordInput(_ key: RecordedKey) {
        guard key.isValid else { return }
        let event = RecordedKey.ChordEvent(code: key.code, pressed: true, flags: key.flags,
                                         inputKind: key.kind, label: key.label)
        if !heldModifiers.isEmpty, event.recordedInput != nil {
            let hasModifierStep = hasCapsLock || hasModifierRelease
            if pendingChanges.count + heldModifiers.count < RecordedKey.modifierChangeLimit {
                guard remainingSteps > inputCount + (hasModifierStep ? 1 : 0) else { return }
                pendingChanges.append(event)
                return
            }
            if let lastModifier = pendingChanges.last(where: { $0.inputKind == nil }) {
                continueHeldModifiers(flags: lastModifier.flags)
                appendSplitInput(key)
                return
            }
        }
        _ = finish()
        append(key)
    }

    public mutating func changeModifier(_ code: UInt16, pressed: Bool, flags: UInt64) {
        changeModifier(.init(code: code, pressed: pressed, flags: flags & KeyModifier.recordableFlags))
    }

    private mutating func changeModifier(_ change: RecordedKey.ChordEvent) {
        let code = change.code
        guard let modifier = KeyModifier(code) else { return }
        if let capsLock = Self.standaloneStep(change) {
            if !heldModifiers.isEmpty,
               pendingChanges.count + heldModifiers.count < RecordedKey.modifierChangeLimit,
               remainingSteps > inputCount {
                pendingChanges.append(change)
            } else if heldModifiers.isEmpty {
                append(capsLock)
            } else {
                continueHeldModifiers(flags: change.flags)
                appendSplitInput(capsLock)
            }
            return
        }
        if change.pressed {
            guard !heldModifiers.contains(code) else { return }
            if pendingChanges.count + heldModifiers.count + 2 > RecordedKey.modifierChangeLimit {
                continueHeldModifiers(flags: change.flags & ~(modifier.mask.rawValue | modifier.sidedMask))
            }
            heldModifiers.insert(code)
        } else {
            guard heldModifiers.remove(code) != nil else { return }
        }

        pendingChanges.append(change)
        if heldModifiers.isEmpty {
            completeModifierGroup()
        }
    }

    public mutating func cancelPendingModifiers() {
        for key in standaloneSteps() { append(key) }
        heldModifiers.removeAll()
        pendingChanges.removeAll()
        carriedPressCount = 0
        splitInputIndex = nil
    }

    private mutating func completeModifierGroup() {
        defer {
            pendingChanges.removeAll()
            carriedPressCount = 0
            splitInputIndex = nil
        }
        let continuation = pendingChanges.dropFirst(carriedPressCount)
        let inputs = continuation.prefix { $0.inputKind != nil }
        let releases = continuation.dropFirst(inputs.count)
        if carriedPressCount > 0, releases.count == carriedPressCount, releases.allSatisfy({
            $0.inputKind == nil && !$0.pressed && Int($0.code) != kVK_CapsLock
        }) {
            // Keep the carried modifiers held through every input before their first release.
            for change in inputs {
                if let input = change.recordedInput { appendSplitInput(input) }
            }
            if let splitInputIndex {
                completedKeys[splitInputIndex].followingModifierReleases = releases.map {
                    .init(code: $0.code, pressed: false, flags: $0.flags)
                }
            }
            return
        }
        if (keepsTypedEventsTogether || inputCount == 0), let step = Self.modifierStep(pendingChanges), step.isValid {
            append(step)
        } else {
            for key in standaloneSteps() { append(key) }
        }
    }

    private func standaloneSteps() -> [RecordedKey] {
        if hasCapsLock { return pendingChanges.compactMap(Self.standaloneStep) }
        // Without Caps Lock, a typed key consumes the modifiers already held at that point.
        var steps: [RecordedKey] = []
        var changes: [RecordedKey.ChordEvent] = []
        var held: Set<UInt16> = []
        for change in pendingChanges {
            if let input = change.recordedInput {
                // Keep completed modifier transitions before the typed step.
                if changes.contains(where: { !$0.pressed }) {
                    let balanced = changes + Self.modifierReleases(after: changes, holding: held)
                    if let step = Self.modifierStep(balanced) { steps.append(step) }
                }
                steps.append(input)
                changes.removeAll()
                held.removeAll()
                continue
            }
            if change.pressed {
                held.insert(change.code)
            } else if held.remove(change.code) == nil {
                continue
            }
            changes.append(change)
            if held.isEmpty {
                if let step = Self.modifierStep(changes) { steps.append(step) }
                changes.removeAll()
            }
        }
        return steps
    }

    private static func modifierStep(_ changes: [RecordedKey.ChordEvent]) -> RecordedKey? {
        guard let first = changes.first, let modifier = KeyModifier(first.code) else { return nil }
        if changes.count == 2 {
            return RecordedKey(kind: .modifier, code: first.code,
                               flags: first.flags & RecordedKey.allowedFlags.rawValue & ~modifier.mask.rawValue,
                               label: modifier.label)
        }
        let tracksFunction = changes.contains { $0.inputKind == nil && Int($0.code) == kVK_Function }
        let names = changes.filter { $0.pressed || Int($0.code) == kVK_CapsLock }.compactMap { change in
            if let input = change.recordedInput {
                return (tracksFunction ? "" : input.functionPrefix) + input.label
            }
            return KeyModifier(change.code)?.label
        }
        let summary = names.joined(separator: " + ")
        return RecordedKey(kind: .modifierChord, code: first.code, flags: 0,
                           label: summary.utf8.count <= 80 ? summary : "Modifier chord",
                           modifierChanges: changes)
    }

    private static func standaloneStep(_ change: RecordedKey.ChordEvent) -> RecordedKey? {
        if let input = change.recordedInput { return input }
        guard let modifier = KeyModifier(change.code), modifier.mask == .maskAlphaShift else { return nil }
        return RecordedKey(kind: .modifier, code: change.code,
                           flags: change.flags & RecordedKey.allowedFlags.rawValue & ~modifier.mask.rawValue,
                           label: modifier.label)
    }

    private mutating func appendSplitInput(_ key: RecordedKey) {
        let index = completedKeys.count
        append(key)
        if completedKeys.count > index { splitInputIndex = index }
    }

    private mutating func append(_ key: RecordedKey) {
        if key.stepCount <= remainingSteps, key.isValid {
            completedKeys.append(key)
        }
    }
}
