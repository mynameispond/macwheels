import AppKit
import ApplicationServices
import CoreGraphics

enum AppPermission: String, CaseIterable, Identifiable, Sendable {
    case inputMonitoring = "ListenEvent"
    case postEvents = "PostEvent"
    case accessibility = "Accessibility"

    var id: Self { self }

    var title: String {
        switch self {
        case .inputMonitoring: "Input Monitoring"
        case .postEvents: "Send Keyboard & Mouse Events"
        case .accessibility: "Accessibility"
        }
    }

    var purpose: String {
        switch self {
        case .inputMonitoring: "Detect wheel shortcuts and side buttons."
        case .postEvents: "Send shortcut, click, and scroll actions."
        case .accessibility: "Control app windows with actions like Close Window."
        }
    }

    var isGranted: Bool {
        switch self {
        case .inputMonitoring: CGPreflightListenEventAccess()
        case .postEvents: CGPreflightPostEventAccess()
        case .accessibility: AXIsProcessTrusted()
        }
    }

    func requestAccess() {
        switch self {
        case .inputMonitoring: _ = CGRequestListenEventAccess()
        case .postEvents: _ = CGRequestPostEventAccess()
        case .accessibility:
            // Use the value of kAXTrustedCheckOptionPrompt, which Swift imports as a mutable C global.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
    }

    @MainActor
    func openSettings() -> Bool {
        let privacy = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        // System Settings groups PostEvent with Accessibility, including when the pane is renamed.
        let anchor = self == .inputMonitoring ? "Privacy_ListenEvent" : "Privacy_Accessibility"
        if let page = URL(string: "\(privacy)?\(anchor)"), NSWorkspace.shared.open(page) {
            return true
        }
        guard let fallback = URL(string: privacy) else { return false }
        return NSWorkspace.shared.open(fallback)
    }

    var resetArguments: [String]? {
        guard Bundle.main.bundleURL.pathExtension == "app",
              let identifier = Bundle.main.bundleIdentifier, !identifier.isEmpty else { return nil }
        return ["reset", rawValue, identifier]
    }

    func resetAccess() throws {
        guard let resetArguments else { throw ResetError.unavailable }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = resetArguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ResetError.unavailable }
    }

    private enum ResetError: Error {
        case unavailable
    }
}
