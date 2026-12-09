import AppKit
import MacWheelsCore
import SwiftUI
import UniformTypeIdentifiers

struct ActionPicker: View {
    let title: String
    let symbol: String
    var isWheelSlot = true
    @Binding var action: MacWheelsCore.Action
    @StateObject private var picker = PickerState()

    var body: some View {
        let actionLabel = !isWheelSlot && action.preset == .none ? "Choose Action…" : action.wheelLabel
        LabeledContent {
            Button {
                picker.query = ""
                picker.isPresented = true
            } label: {
                HStack(spacing: 6) {
                    ActionIcon(
                        preset: action.preset, iconOverride: action.displayIconOverride, applicationURL: action.applicationURL
                    )
                        .accessibilityHidden(true)
                    Text(actionLabel)
                    Image(systemName: "chevron.up.chevron.down").accessibilityHidden(true)
                }
            }
            .accessibilityLabel("\(title) action")
            .accessibilityValue(actionLabel)
            .sheet(isPresented: $picker.isPresented) {
                ActionLibrary(
                    title: title, selected: action.preset, includesEmptyAction: isWheelSlot, query: $picker.query,
                    choose: select, cancel: { picker.isPresented = false }
                )
            }
        } label: {
            Label(isWheelSlot ? title : "Action", systemImage: symbol)
        }

        switch action.preset {
        case .custom:
            if isWheelSlot {
                TextField("\(title) name", text: appearanceText(for: \.customName), prompt: Text("e.g. Quick note"))
                TextField("\(title) icon", text: appearanceText(for: \.customIcon), prompt: Text("Emoji or SF Symbol"))
            }
            LabeledContent("Key sequence") {
                Button("Record…") { picker.isRecording = true }
                    .accessibilityLabel("Record \(title) shortcut")
                    .sheet(isPresented: $picker.isRecording) {
                        ShortcutRecorderView(title: title) { keys in
                            action.recordedKeys = keys
                            action.shortcut = ""
                        }
                    }
            }
            if let keys = action.recordedKeys {
                LabeledContent(keys.map(\.displayName).joined(separator: ", ")) {
                    Button("Enter Manually") { action.recordedKeys = nil }
                }
            } else {
                TextField("\(title) shortcut", text: $action.shortcut, prompt: Text("Cmd+K, Cmd+C"))
                    .textFieldStyle(.roundedBorder)
            }
        case .openWebsite:
            TextField("\(title) website", text: website, prompt: Text("https://example.com"))
                .textFieldStyle(.roundedBorder)
        case .openApp, .openFile:
            LabeledContent {
                Button(action.preset == .openApp ? "Choose App…" : "Choose File…", action: chooseTarget)
                    .accessibilityLabel("\(title): \(action.preset == .openApp ? "Choose app" : "Choose file")")
            } label: {
                if let target = action.target {
                    Text(URL(fileURLWithPath: target).lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(target)
                } else {
                    Text(action.preset == .openApp ? "Application" : "File")
                }
            }
            if action.preset == .openApp {
                TextField("Name", text: appearanceText(for: \.appName), prompt: Text("Use app name"))
                    .accessibilityLabel("\(title) app name")
                TextField("Icon", text: appearanceText(for: \.appIcon), prompt: Text("Use app icon or enter Emoji / SF Symbol"))
                    .accessibilityLabel("\(title) app icon")
            }
        default:
            EmptyView()
        }
    }

    private func appearanceText(for keyPath: WritableKeyPath<MacWheelsCore.Action, String?>) -> Binding<String> {
        Binding(
            get: { action[keyPath: keyPath] ?? "" },
            set: { action[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
        )
    }

    private var website: Binding<String> {
        Binding(
            get: { action.target ?? "" },
            set: { action.target = $0.isEmpty ? nil : $0 }
        )
    }

    private func select(_ preset: Preset) {
        if action.preset != preset {
            var selected = action
            selected.preset = preset
            selected.target = nil
            action = selected
        }
        picker.isPresented = false
    }

    private func chooseTarget() {
        guard let window = NSApp.keyWindow else { return }
        let preset = action.preset
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false

        if preset == .openApp {
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        }

        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url, action.preset == preset else { return }
            action.target = url.path
        }
    }
}

private struct ActionLibrary: View {
    let title: String
    let selected: Preset
    let includesEmptyAction: Bool
    @Binding var query: String
    let choose: (Preset) -> Void
    let cancel: () -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        let matches = Preset.matching(query).filter { includesEmptyAction || $0 != .none }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                TextField("Search actions", text: $query, prompt: Text("Search actions"))
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .onSubmit {
                        if matches.count == 1, let result = matches.first { choose(result) }
                    }
            }
            .padding(14)

            Divider()
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Preset.Category.allCases) { category in
                            let actions = matches.filter { $0.category == category }
                            if !actions.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(category.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .accessibilityAddTraits(.isHeader)
                                    ForEach(actions) { preset in
                                        Button {
                                            choose(preset)
                                        } label: {
                                            HStack {
                                                if preset.wheelSymbol != nil {
                                                    ActionIcon(preset: preset)
                                                        .frame(width: 20)
                                                        .accessibilityHidden(true)
                                                }
                                                Text(preset.label)
                                                Spacer()
                                                if preset == selected {
                                                    Image(systemName: "checkmark")
                                                        .foregroundStyle(.tint)
                                                        .accessibilityHidden(true)
                                                }
                                            }
                                            .padding(.vertical, 5)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(preset == selected ? .isSelected : [])
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 360, height: 400)
        .onAppear { searchFocused = true }
    }
}

@MainActor
private final class PickerState: ObservableObject {
    @Published var query = ""
    @Published var isPresented = false
    @Published var isRecording = false
}
