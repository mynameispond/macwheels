import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem
import MacWheelsCore
import SwiftUI

struct ShortcutRecorderView: View {
    let title: String
    let accept: ([RecordedKey]) -> Void
    let singleChord: Bool
    @StateObject private var capture: KeyboardCapture
    @Environment(\.dismiss) private var dismiss

    private var recordedLabel: String {
        if singleChord, let key = capture.keys.first, let hotkey = WheelHotkey(recording: key) {
            return hotkey.label
        }
        return capture.keys.map(\.displayName).joined(separator: ", ")
    }

    init(title: String, singleChord: Bool = false, accept: @escaping ([RecordedKey]) -> Void) {
        self.title = title
        self.singleChord = singleChord
        self.accept = accept
        _capture = StateObject(wrappedValue: KeyboardCapture(singleChord: singleChord))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Record \(title) shortcut")
                .font(.headline)
            Text(singleChord
                 ? "Hold any modifiers and press one key."
                 : "Press the keys in order. Up to \(RecordedKey.limit) keys can be recorded.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                Text(capture.keys.isEmpty ? "Waiting for keys…" : recordedLabel)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(capture.keys.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: 72)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(singleChord ? "Recorded wheel shortcut" : "Recorded sequence")
            .accessibilityValue(recordedLabel)

            Text("Press Control-Return to use the recording or Control-Esc to cancel.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                Button("Clear", action: capture.clear)
                    .disabled(capture.keys.isEmpty)
                Spacer()
                Button("Cancel") { dismiss() }
                Button(singleChord ? "Use Shortcut" : "Use Sequence") {
                    accept(capture.finish())
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(capture.keys.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background {
            RecordingWindowReader { window in
                capture.observe(window) { [accept, dismiss] command in
                    if case .use(let keys) = command { accept(keys) }
                    dismiss()
                }
            }
            .accessibilityHidden(true)
        }
        .onDisappear { capture.observe(nil) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if let window = note.object as? NSWindow { capture.windowResigned(window) }
        }
    }
}

private struct RecordingWindowReader: NSViewRepresentable {
    let resolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> Reader {
        Reader(resolve: resolve)
    }

    func updateNSView(_ view: Reader, context: Context) {}

    final class Reader: NSView {
        private let resolve: (NSWindow?) -> Void

        init(resolve: @escaping (NSWindow?) -> Void) {
            self.resolve = resolve
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            resolve(window)
        }
    }
}

@MainActor
final class KeyboardCapture: ObservableObject {
    enum Command {
        case use([RecordedKey])
        case cancel
    }

    private static weak var recordingWindow: NSWindow?

    static var isRecording: Bool {
        guard let recordingWindow else { return false }
        return NSApp.isActive && NSApp.keyWindow === recordingWindow
    }

    private let singleChord: Bool
    @Published private(set) var keys: [RecordedKey] = []
    private var recorder = KeySequenceRecorder()
    private weak var window: NSWindow?
    private var token: Any?

    init(singleChord: Bool) {
        self.singleChord = singleChord
    }

    func observe(_ window: NSWindow?, onCommand: @escaping (Command) -> Void = { _ in }) {
        if let previous = self.window, previous === Self.recordingWindow {
            Self.recordingWindow = nil
        }
        if let token {
            NSEvent.removeMonitor(token)
            self.token = nil
        }
        self.window = window
        _ = finish()
        guard let window else { return }
        Self.recordingWindow = window

        token = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .systemDefined]) { [weak self] event in
            nonisolated(unsafe) let event = event
            let consumed = MainActor.assumeIsolated { self?.capture(event, onCommand: onCommand) ?? false }
            return consumed ? nil : event
        }
    }

    func windowResigned(_ window: NSWindow) {
        if window === self.window { _ = finish() }
    }

    func clear() {
        recorder = KeySequenceRecorder()
        keys = []
    }

    func finish() -> [RecordedKey] {
        recorder.finish()
    }

    private func capture(_ event: NSEvent, onCommand: (Command) -> Void) -> Bool {
        guard let window, NSApp.isActive, NSApp.keyWindow === window,
              event.window == nil || event.window === window else { return false }

        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == ActionPerformer.keyboardEventTag {
            return true
        }
        if event.type == .keyDown,
           event.modifierFlags.intersection([.control, .command, .option, .shift, .function]) == .control,
           [kVK_Return, kVK_Escape].contains(Int(event.keyCode)) {
            if !event.isARepeat {
                if event.keyCode == kVK_Escape {
                    onCommand(.cancel)
                } else {
                    let finished = recorder.finishConfirmingWithControl()
                    if !finished.isEmpty { onCommand(.use(finished)) }
                }
            }
            return true
        }
        let flags = UInt64(event.modifierFlags.rawValue)
        switch event.type {
        case .keyDown:
            if singleChord {
                guard !event.isARepeat else { return true }
                recorder = KeySequenceRecorder()
            }
            recorder.recordKey(event.keyCode, flags: flags, label: keyLabel(event), isRepeat: event.isARepeat)
        case .flagsChanged where !singleChord:
            if let modifier = KeyModifier(event.keyCode) {
                recorder.changeModifier(event.keyCode, pressed: modifier.isPressed(flags: flags), flags: flags)
            }
        case .systemDefined:
            guard !singleChord, event.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS else { return false }
            let data = event.data1
            if (data >> 8) & 0xFF == 0x0A, data & 1 == 0 {
                let code = UInt16((data >> 16) & 0xFFFF)
                recorder.recordMedia(code, flags: flags, label: mediaLabel(code))
            }
        default:
            break
        }

        if keys != recorder.keys { keys = recorder.keys }
        return true
    }

    private func keyLabel(_ event: NSEvent) -> String {
        switch Int(event.keyCode) {
        case kVK_Escape: return "Esc"
        case kVK_Return: return "Return"
        case kVK_ANSI_KeypadEnter: return "Keypad Enter"
        case kVK_Tab: return "Tab"
        case kVK_Space: return "Space"
        case kVK_Delete: return "Delete"
        case kVK_ForwardDelete: return "Forward Delete"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "Home"
        case kVK_End: return "End"
        case kVK_PageUp: return "Page Up"
        case kVK_PageDown: return "Page Down"
        case kVK_Help: return "Help"
        default:
            let label = event.charactersIgnoringModifiers ?? ""
            if let scalar = label.unicodeScalars.first, (0xF704...0xF726).contains(scalar.value) {
                return "F\(scalar.value - 0xF703)"
            }
            if !label.isEmpty, label.utf8.count <= 40,
               !label.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || (0xE000...0xF8FF).contains($0.value) }) {
                let name = label.uppercased()
                return event.modifierFlags.contains(.numericPad) ? "Keypad \(name)" : name
            }
            return "Key \(event.keyCode)"
        }
    }

    private func mediaLabel(_ code: UInt16) -> String {
        switch Int32(code) {
        case NX_KEYTYPE_SOUND_UP: "Volume Up"
        case NX_KEYTYPE_SOUND_DOWN: "Volume Down"
        case NX_KEYTYPE_MUTE: "Mute"
        case NX_KEYTYPE_PLAY: "Play / Pause"
        case NX_KEYTYPE_NEXT: "Next Track"
        case NX_KEYTYPE_PREVIOUS: "Previous Track"
        case NX_KEYTYPE_BRIGHTNESS_UP: "Brightness Up"
        case NX_KEYTYPE_BRIGHTNESS_DOWN: "Brightness Down"
        case NX_KEYTYPE_ILLUMINATION_UP: "Keyboard Brightness Up"
        case NX_KEYTYPE_ILLUMINATION_DOWN: "Keyboard Brightness Down"
        case NX_KEYTYPE_EJECT: "Eject"
        default: "Media Key \(code)"
        }
    }
}
