import AppKit
import Darwin

@MainActor
final class WheelPointer {
    private let backgroundAccess = BackgroundCursorAccess()
    private var previous: NSCursor?
    private var usesBackgroundAccess = false

    func show() {
        if previous == nil {
            let canSetInBackground = backgroundAccess?.setEnabled(true) ?? false
            guard canSetInBackground || NSApp.isActive else { return }
            usesBackgroundAccess = canSetInBackground
            previous = NSCursor.currentSystem ?? .arrow
        }
        NSCursor.pointingHand.set()
    }

    func hide() {
        guard let previous else { return }
        previous.set()
        if usesBackgroundAccess {
            backgroundAccess?.setEnabled(false)
            usesBackgroundAccess = false
        }
        self.previous = nil
    }
}

private struct BackgroundCursorAccess {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    private let connection: Int32
    private let setProperty: SetProperty

    init?() {
        // Resolve the private API at runtime so a macOS change cannot prevent launch.
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let library = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        guard let main = dlsym(library, "SLSMainConnectionID"),
              let set = dlsym(library, "SLSSetConnectionProperty") else {
            dlclose(library)
            return nil
        }

        connection = unsafeBitCast(main, to: MainConnection.self)()
        setProperty = unsafeBitCast(set, to: SetProperty.self)
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        let key = "SetsCursorInBackground" as CFString
        return setProperty(connection, connection, key, enabled ? kCFBooleanTrue : kCFBooleanFalse) == 0
    }
}
