import AppKit
import MacWheelsCore
import Observation
import ServiceManagement

@MainActor
@Observable
final class AppModel {
    private let monitor = MouseMonitor()
    private var settingsLocation: SettingsStore.Location

    private(set) var settings = Settings()
    private(set) var loadError: String?
    private(set) var grantedPermissions: Set<AppPermission> = []
    private(set) var resettingPermission: AppPermission?
    private(set) var resetPermissions: Set<AppPermission> = []
    private(set) var permissionMessage: String?
    private(set) var status: MouseMonitor.Status = .permissions
    private(set) var paused = false
    private(set) var loginStatus: SMAppService.Status = .notRegistered

    init(settingsLocation: SettingsStore.Location) {
        self.settingsLocation = settingsLocation
        reloadSettings()
    }

    var statusLabel: String {
        if loadError != nil { return "Settings unavailable" }
        if !resetPermissions.isEmpty { return "Reopen required" }
        switch status {
        case .active: return grantedPermissions.contains(.accessibility) ? "Ready" : "Accessibility needed"
        case .paused: return "Paused"
        case .permissions: return "Permissions needed"
        case .unavailable: return "Mouse monitoring unavailable"
        }
    }

    func reloadSettings() {
        do {
            settings = try settingsLocation.load()
            loadError = nil
        } catch {
            loadError = "MacWheels couldn’t read settings. Side buttons are passed through. Check the MacWheels settings files in Application Support, then reload."
        }
        refresh()
    }

    func save(_ draft: Settings) throws {
        guard loadError == nil else { return }
        try settingsLocation.save(draft)
        settings = draft
        refresh()
    }

    func refresh() {
        let canRun = loadError == nil && resettingPermission == nil && resetPermissions.isEmpty
        monitor.update(settings: canRun ? settings : nil, paused: paused)
        status = monitor.refresh()
        var granted: Set<AppPermission> = []
        if monitor.canListen { granted.insert(.inputMonitoring) }
        if monitor.canPost { granted.insert(.postEvents) }
        if AppPermission.accessibility.isGranted { granted.insert(.accessibility) }
        grantedPermissions = granted.subtracting(resetPermissions)
        loginStatus = SMAppService.mainApp.status
    }

    func togglePause() {
        paused.toggle()
        refresh()
    }

    func requestAccess(_ permission: AppPermission) {
        permissionMessage = nil
        permission.requestAccess()
        refresh()
        if !grantedPermissions.contains(permission) { openPermissionSettings(permission) }
    }

    func openPermissionSettings(_ permission: AppPermission) {
        if !permission.openSettings() {
            permissionMessage = "Open System Settings → Privacy & Security to manage \(permission.title)."
        }
    }

    func resetAccess(_ permission: AppPermission) async {
        guard resettingPermission == nil else { return }
        let hasAccessibility = grantedPermissions.contains(.accessibility)
        resettingPermission = permission
        permissionMessage = nil
        monitor.stop()
        defer {
            resettingPermission = nil
            refresh()
        }
        do {
            try await Task.detached { try permission.resetAccess() }.value
            resetPermissions.insert(permission)
            if hasAccessibility && permission != .accessibility {
                permissionMessage = resetGuidance(for: permission)
                _ = permission.openSettings()
            }
        } catch {
            let opened = permission.openSettings()
            let location = opened ? "System Settings" : "System Settings → Privacy & Security"
            permissionMessage = "macOS couldn’t reset \(permission.title). Turn off or remove MacWheels in \(location), then reopen MacWheels."
        }
    }

    private func resetGuidance(for permission: AppPermission) -> String {
        if permission == .inputMonitoring {
            return "If Input Monitoring stays granted, turn off MacWheels there. If it still has access, also check Accessibility or Device Control and Data Access."
        }
        return "Accessibility may still allow event sending. To turn off that access, turn off MacWheels under Accessibility or Device Control and Data Access. This can also affect other permissions."
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        defer { refresh() }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    func cancelWheel() {
        monitor.cancelWheel()
    }

    func settingsWindowBecameKey() {
        monitor.cancelKeyboardWheelForWindowInput()
    }

    func recoverWheel() {
        monitor.recoverWheel()
    }

    func stop() {
        monitor.stop()
    }
}
