import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem

public struct WheelHotkey: Codable, Equatable {
    public struct Signature: Hashable {
        private let keyCode: CGKeyCode
        private let modifiers: UInt64

        public init(keyCode: CGKeyCode, flags: UInt64) {
            self.keyCode = keyCode
            modifiers = WheelHotkey.normalizedModifiers(flags, for: keyCode)
        }
    }

    private static let modifierMask: CGEventFlags = [
        .maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn
    ]

    private static let physicalSides: [(CGEventFlags, UInt64)] = [
        (.maskCommand, UInt64(NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK)),
        (.maskAlternate, UInt64(NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK)),
        (.maskControl, UInt64(NX_DEVICELCTLKEYMASK | NX_DEVICERCTLKEYMASK)),
        (.maskShift, UInt64(NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK))
    ]

    public let keyCode: CGKeyCode
    public let modifiers: UInt64
    public let keyLabel: String

    public init?(recording: RecordedKey) {
        guard recording.kind == .key, recording.isValid, KeyModifier(recording.code) == nil else { return nil }
        keyCode = recording.code
        modifiers = Self.normalizedModifiers(recording.flags, for: recording.code)
        keyLabel = recording.label
    }

    var isValid: Bool {
        guard modifiers == Self.normalizedModifiers(modifiers, for: keyCode),
              KeyModifier(keyCode) == nil else { return false }
        return RecordedKey(kind: .key, code: keyCode, flags: modifiers, label: keyLabel).isValid
    }

    public var label: String {
        RecordedKey(kind: .key, code: keyCode, flags: modifiers, label: keyLabel).displayName
    }

    public var signature: Signature {
        Signature(keyCode: keyCode, flags: modifiers)
    }

    public func matches(keyCode: CGKeyCode, flags: UInt64) -> Bool {
        signature == Signature(keyCode: keyCode, flags: flags)
    }

    private static func normalizedModifiers(_ flags: UInt64, for keyCode: CGKeyCode) -> UInt64 {
        var mask = modifierMask
        if KeyModifier.functionFlagIsIntrinsic(for: keyCode) { mask.remove(.maskSecondaryFn) }
        return flags & mask.rawValue
    }

    func heldModifierFlags(atActivation flags: UInt64) -> UInt64 {
        Self.physicalSides.reduce(modifiers) { required, modifier in
            guard modifiers & modifier.0.rawValue != 0 else { return required }
            return required | (flags & modifier.1)
        }
    }
}
