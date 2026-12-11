import MacWheelsCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @StateObject private var editor: SettingsEditor

    init(model: AppModel) {
        self.model = model
        _editor = StateObject(wrappedValue: SettingsEditor(settings: model.settings))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Wheels") {
                    if editor.draft.wheels.isEmpty {
                        Text("Add a wheel to give it a keyboard shortcut and actions.")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Edit wheel", selection: $editor.selectedWheelID) {
                            ForEach(editor.draft.wheels) { wheel in
                                Text(wheel.name.isEmpty ? "Untitled Wheel" : wheel.name)
                                    .tag(Optional(wheel.id))
                            }
                        }
                    }

                    HStack {
                        Button("Add Wheel", action: editor.addWheel)
                        if editor.selectedWheel != nil {
                            Button("Delete Wheel", role: .destructive) {
                                editor.isConfirmingDeletion = true
                            }
                        }
                    }
                }
                .disabled(model.loadError != nil)

                MouseButtonsSection(editor: editor)
                    .disabled(model.loadError != nil)

                if let selected = editor.selectedWheel {
                    WheelSettingsFields(wheel: editor.binding(for: selected)) {
                        editor.recordingWheel = selected
                    }
                    .id(selected.id)
                    .disabled(model.loadError != nil)
                }

                PermissionsSection(model: model, editor: editor)

                Section("General") {
                    Toggle("Launch at login", isOn: Binding(
                        get: { model.loginStatus == .enabled || model.loginStatus == .requiresApproval },
                        set: { enabled in
                            do {
                                try model.setLaunchAtLogin(enabled)
                                editor.errorMessage = nil
                            } catch {
                                editor.errorMessage = error.localizedDescription
                            }
                        }
                    ))
                    if model.loginStatus == .requiresApproval {
                        Button("Open Login Items Settings") {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Label(model.statusLabel, systemImage: model.statusLabel == "Ready" ? "checkmark.circle" : "circle.dotted")
                    .foregroundStyle(.secondary)
                Spacer()
                if model.loadError != nil || editor.hasSaveConflict {
                    Button("Reload Settings") {
                        if editor.hasSaveConflict && editor.draft != model.settings {
                            editor.isConfirmingReload = true
                        } else {
                            reload()
                        }
                    }
                    .confirmationDialog("Replace unsaved edits?", isPresented: $editor.isConfirmingReload) {
                        Button("Reload Settings", role: .destructive, action: reload)
                    } message: {
                        Text("Reloading will replace the edits in this window with the settings saved on disk.")
                    }
                } else {
                    Button("Revert") {
                        editor.replaceDraft(with: model.settings)
                    }
                    .disabled(editor.draft == model.settings)
                    Button("Save Changes", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(editor.draft == model.settings)
                }
            }
            .padding(16)

            if let message = model.loadError ?? editor.saveConflict?.localizedDescription ?? editor.errorMessage {
                Text(message)
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .textSelection(.enabled)
            }
        }
        .onChange(of: editor.draft) { _, _ in
            editor.errorMessage = nil
        }
        .sheet(item: $editor.recordingWheel) { wheel in
            ShortcutRecorderView(title: wheel.name, singleChord: true) { keys in
                if let key = keys.first, let shortcut = WheelHotkey(recording: key) {
                    editor.setShortcut(shortcut, for: wheel.id)
                }
            }
        }
        .confirmationDialog("Delete this wheel?", isPresented: $editor.isConfirmingDeletion, presenting: editor.selectedWheel) { wheel in
            Button("Delete \(wheel.name)", role: .destructive) {
                editor.deleteWheel(wheel.id)
            }
        } message: { _ in
            Text("Any mouse buttons assigned to this wheel will pass through when you save.")
        }
    }

    private func save() {
        do {
            try model.save(editor.draft)
            editor.errorMessage = nil
        } catch {
            editor.saveConflict = error as? SettingsStore.SaveConflict
            editor.errorMessage = editor.hasSaveConflict ? nil : error.localizedDescription
        }
    }

    private func reload() {
        model.reloadSettings()
        guard model.loadError == nil else { return }
        editor.replaceDraft(with: model.settings)
        editor.saveConflict = nil
    }
}

private enum MouseButtonMode: String, CaseIterable {
    case passThrough = "Pass Through"
    case runAction = "Run Action"
    case openWheel = "Open Wheel"

    init(_ binding: SideButtonBinding) {
        switch binding {
        case .passThrough: self = .passThrough
        case .runAction: self = .runAction
        case .openWheel: self = .openWheel
        }
    }
}

private struct MouseButtonsSection: View {
    @ObservedObject var editor: SettingsEditor

    var body: some View {
        Section("Mouse Buttons") {
            ForEach(SideButton.allCases) { button in
                Picker(button.label, selection: editor.mouseMode(for: button)) {
                    ForEach(MouseButtonMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue)
                            .tag(mode)
                            .disabled(mode == .openWheel && editor.draft.wheels.isEmpty)
                    }
                }

                switch editor.draft.binding(for: button) {
                case .passThrough:
                    EmptyView()
                case .runAction:
                    ActionPicker(title: button.label, symbol: "bolt", isWheelSlot: false, action: editor.mouseAction(for: button))
                case .openWheel:
                    Picker("Wheel", selection: editor.mouseWheel(for: button)) {
                        ForEach(editor.draft.wheels) { wheel in
                            Text(wheel.name.isEmpty ? "Untitled Wheel" : wheel.name)
                                .tag(Optional(wheel.id))
                        }
                    }
                    .accessibilityLabel("\(button.label) wheel")
                }
            }
        }
    }
}

private struct PermissionsSection: View {
    let model: AppModel
    @ObservedObject var editor: SettingsEditor

    var body: some View {
        Section("Permissions") {
            ForEach(AppPermission.allCases) { permission in
                permissionRow(permission)
            }
            Text("On some macOS versions, Accessibility or Device Control and Data Access also grants input monitoring and event sending.")
                .foregroundStyle(.secondary)
            if !model.resetPermissions.isEmpty {
                Text("Quit and reopen MacWheels after resetting access. Wheel input stays paused until you reopen.")
                    .foregroundStyle(.secondary)
            } else if model.grantedPermissions.count < AppPermission.allCases.count {
                Text("If MacWheels is missing from System Settings, use Add (+) and choose the app. Reopen MacWheels if its status needs to refresh.")
                    .foregroundStyle(.secondary)
            }
            if let message = model.permissionMessage {
                Text(message).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Reset permission?", isPresented: $editor.isConfirmingReset, presenting: editor.permissionToReset) { permission in
            Button("Reset \(permission.title)", role: .destructive) {
                Task { await model.resetAccess(permission) }
            }
        } message: { permission in
            Text("Clear the macOS decision for \(permission.title) for MacWheels. You can request it again after reopening the app.")
        }
    }

    private func permissionRow(_ permission: AppPermission) -> some View {
        let granted = model.grantedPermissions.contains(permission)
        let reset = model.resetPermissions.contains(permission)
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(permission.title) {
                Text(granted ? "Granted" : reset ? "Reopen to check" : "Not granted")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("permission-status-\(permission.rawValue)")
            }
            Text(permission.purpose)
                .foregroundStyle(.secondary)
            HStack {
                Button("Request Access") { model.requestAccess(permission) }
                    .accessibilityLabel("Request \(permission.title)")
                    .disabled(granted || reset)
                Button("Open System Settings") { model.openPermissionSettings(permission) }
                    .accessibilityLabel("Open System Settings for \(permission.title)")
                Button("Reset Access…") {
                    editor.permissionToReset = permission
                    editor.isConfirmingReset = true
                }
                .accessibilityLabel("Reset \(permission.title)")
                .disabled(reset)
            }
            .disabled(model.resettingPermission != nil)
        }
    }
}

private struct WheelSettingsFields: View {
    @Binding var wheel: Wheel
    let record: () -> Void

    var body: some View {
        Section("Selected Wheel") {
            TextField("Name", text: $wheel.name)
                .accessibilityIdentifier("wheel-name")
            LabeledContent("Keyboard shortcut") {
                if let shortcut = wheel.keyboardShortcut {
                    Text(shortcut.label).foregroundStyle(.secondary)
                    Button("Clear") { wheel.keyboardShortcut = nil }
                        .accessibilityLabel("Clear wheel keyboard shortcut")
                }
                Button("Record…", action: record)
                    .accessibilityLabel("Record wheel keyboard shortcut")
            }
            if wheel.requiresKeyboardShortcut && wheel.keyboardShortcut == nil {
                Text("Record a keyboard shortcut before saving this wheel.")
                    .foregroundStyle(.secondary)
            }
        }

        Section("Wheel Actions") {
            ForEach(WheelSlot.allCases) { slot in
                ActionPicker(title: slot.label, symbol: slot.symbol, action: $wheel[slot])
            }
        }
    }
}

@MainActor
private final class SettingsEditor: ObservableObject {
    @Published var draft: MacWheelsCore.Settings
    @Published var selectedWheelID: Wheel.ID?
    @Published var recordingWheel: Wheel?
    @Published var isConfirmingDeletion = false
    @Published var permissionToReset: AppPermission?
    @Published var isConfirmingReset = false
    @Published var saveConflict: SettingsStore.SaveConflict?
    @Published var isConfirmingReload = false
    @Published var errorMessage: String?

    var hasSaveConflict: Bool { saveConflict != nil }

    init(settings: MacWheelsCore.Settings) {
        draft = settings
        selectedWheelID = settings.wheels.first?.id
    }

    var selectedWheel: Wheel? {
        draft.wheels.first { $0.id == selectedWheelID }
    }

    func replaceDraft(with settings: MacWheelsCore.Settings) {
        draft = settings
        if selectedWheel == nil { selectedWheelID = draft.wheels.first?.id }
        errorMessage = nil
    }

    func addWheel() {
        let wheel = Wheel(name: "New Wheel")
        draft.wheels.append(wheel)
        selectedWheelID = wheel.id
        errorMessage = nil
    }

    func deleteWheel(_ id: Wheel.ID) {
        draft.removeWheel(id)
        if selectedWheelID == id { selectedWheelID = draft.wheels.first?.id }
        errorMessage = nil
    }

    func setShortcut(_ shortcut: WheelHotkey, for id: Wheel.ID) {
        guard let index = draft.wheels.firstIndex(where: { $0.id == id }) else { return }
        draft.wheels[index].keyboardShortcut = shortcut
    }

    func binding(for wheel: Wheel) -> Binding<Wheel> {
        Binding(
            get: { self.draft.wheels.first { $0.id == wheel.id } ?? wheel },
            set: { updated in
                if let index = self.draft.wheels.firstIndex(where: { $0.id == wheel.id }) {
                    self.draft.wheels[index] = updated
                }
            }
        )
    }

    func mouseMode(for button: SideButton) -> Binding<MouseButtonMode> {
        Binding(
            get: { MouseButtonMode(self.draft.binding(for: button)) },
            set: { mode in
                guard mode != MouseButtonMode(self.draft.binding(for: button)) else { return }
                switch mode {
                case .passThrough:
                    self.draft.assign(.passThrough, to: button)
                case .runAction:
                    self.draft.assign(.runAction(Action()), to: button)
                case .openWheel:
                    if let wheel = self.selectedWheel ?? self.draft.wheels.first {
                        self.draft.assign(.openWheel(wheel.id), to: button)
                    }
                }
            }
        )
    }

    func mouseAction(for button: SideButton) -> Binding<MacWheelsCore.Action> {
        Binding(
            get: {
                if case .runAction(let action) = self.draft.binding(for: button) { return action }
                return Action()
            },
            set: { action in
                guard case .runAction = self.draft.binding(for: button) else { return }
                self.draft.assign(.runAction(action), to: button)
            }
        )
    }

    func mouseWheel(for button: SideButton) -> Binding<Wheel.ID?> {
        Binding(
            get: { self.draft.wheelID(for: button) },
            set: { id in
                guard case .openWheel = self.draft.binding(for: button), let id else { return }
                self.draft.assign(.openWheel(id), to: button)
            }
        )
    }
}
