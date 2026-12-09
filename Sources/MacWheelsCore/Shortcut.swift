import Carbon.HIToolbox
import CoreGraphics
import Foundation

public struct Shortcut: Equatable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: UInt64

        public init(rawValue: UInt64) {
            self.rawValue = rawValue
        }

        public static let command = Self(rawValue: CGEventFlags.maskCommand.rawValue)
        public static let control = Self(rawValue: CGEventFlags.maskControl.rawValue)
        public static let option = Self(rawValue: CGEventFlags.maskAlternate.rawValue)
        public static let shift = Self(rawValue: CGEventFlags.maskShift.rawValue)
    }

    public let keyCode: CGKeyCode
    public let modifiers: Modifiers

    public init(_ keyCode: Int, _ modifiers: Modifiers) {
        self.keyCode = CGKeyCode(keyCode)
        self.modifiers = modifiers
    }

    public static func parse(_ sequence: String) throws -> [Shortcut] {
        let chords = sequence.split(separator: ",", omittingEmptySubsequences: false)
        guard sequence.utf8.count <= 512, !sequence.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (1...16).contains(chords.count) else {
            throw ParseError.invalidSequence
        }

        return try chords.map { chord in
            let parts = chord.split(separator: "+", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces).lowercased()
            }
            guard let key = parts.last, let code = keys[key] else {
                throw ParseError.invalidChord(String(chord))
            }

            var modifiers: Modifiers = []
            for part in parts.dropLast() {
                guard let modifier = modifierNames[part], !modifiers.contains(modifier) else {
                    throw ParseError.invalidChord(String(chord))
                }
                modifiers.insert(modifier)
            }
            return Shortcut(code, modifiers)
        }
    }

    private enum ParseError: LocalizedError {
        case invalidSequence
        case invalidChord(String)

        var errorDescription: String? {
            switch self {
            case .invalidSequence: "Enter up to 16 shortcuts separated by commas, such as Cmd+K, Cmd+C."
            case let .invalidChord(chord): "Invalid shortcut “\(chord)”. Use Cmd, Ctrl, Option or Shift with a key."
            }
        }
    }

    private static let modifierNames: [String: Modifiers] = [
        "cmd": .command, "command": .command, "ctrl": .control, "control": .control,
        "option": .option, "alt": .option, "shift": .shift
    ]

    private static let keys = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
        "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
        "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
        "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
        "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8,
        "9": kVK_ANSI_9, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash,
        "comma": kVK_ANSI_Comma, "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow,
        "down": kVK_DownArrow, "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp,
        "pagedown": kVK_PageDown, "tab": kVK_Tab, "space": kVK_Space, "return": kVK_Return,
        "enter": kVK_Return, "escape": kVK_Escape, "esc": kVK_Escape, "delete": kVK_Delete,
        "forwarddelete": kVK_ForwardDelete, "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4,
        "f5": kVK_F5, "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10,
        "f11": kVK_F11, "f12": kVK_F12
    ]
}
