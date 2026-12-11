import AppKit
import CryptoKit
import Darwin
import MacWheelsCore

private func userRuntimeDirectory() throws -> URL {
    let size = confstr(_CS_DARWIN_USER_DIR, nil, 0)
    guard size > 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    var buffer = [CChar](repeating: 0, count: size)
    let length = confstr(_CS_DARWIN_USER_DIR, &buffer, size)
    guard length > 0, length <= size else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    let directory = String(decoding: buffer.dropLast().map(UInt8.init(bitPattern:)), as: UTF8.self)
    return URL(filePath: directory, directoryHint: .isDirectory)
}

private func instanceLockPath(for settingsIdentity: String) throws -> String {
    let identity = SHA256.hash(data: Data(settingsIdentity.utf8))
        .map { String(format: "%02x", $0) }.joined()
    return try userRuntimeDirectory()
        .appending(path: ".com.peera.macwheels.\(identity).lock").path
}

final class LaunchReadiness {
    private let path: String
    private let descriptor: Int32

    init?() {
        guard let path = Self.path(for: getpid()) else { return nil }
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        self.path = path
        self.descriptor = fd
    }

    deinit {
        unlink(path)
        close(descriptor)
    }

    static func isReady(_ pid: pid_t) -> Bool {
        guard let path = path(for: pid) else { return false }
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return flock(fd, LOCK_SH | LOCK_NB) == -1 && errno == EWOULDBLOCK
    }

    private static func path(for pid: pid_t) -> String? {
        try? userRuntimeDirectory().appending(path: ".com.peera.macwheels.ready.\(pid).lock").path
    }
}

@MainActor
private func runMacWheels() {
    let app = NSApplication.shared
    let bundleID = Bundle.main.bundleIdentifier ?? "com.peera.macwheels"
    let current = NSRunningApplication.current
    let currentLaunch = (current.launchDate ?? .distantPast, current.processIdentifier)

    // A copy from before the lock was introduced can already be running.
    if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: {
        !$0.isTerminated && $0.processIdentifier != current.processIdentifier &&
            ($0.launchDate ?? .distantPast, $0.processIdentifier) < currentLaunch
    }) {
        existing.activate(options: [])
        return
    }

    let settingsLocation: SettingsStore.Location
    do {
        settingsLocation = try SettingsStore.Location(
            URL.applicationSupportDirectory.appending(path: "MacWheels", directoryHint: .isDirectory)
        )
    } catch {
        reportStartupError("MacWheels couldn’t access its settings folder. Check the folder or volume, then reopen MacWheels. \(error.localizedDescription)")
        return
    }

    // Profiles that share settings must share this lock, even if their folders are read-only.
    let lockPath: String
    do {
        lockPath = try instanceLockPath(for: settingsLocation.lockIdentity)
    } catch {
        reportInstanceLockError(error)
        return
    }

    let descriptor = Darwin.open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else {
        reportInstanceLockError(NSError(domain: NSPOSIXErrorDomain, code: Int(errno)))
        return
    }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
        if errno != EWOULDBLOCK { reportInstanceLockError(NSError(domain: NSPOSIXErrorDomain, code: Int(errno))) }
        return
    }

    let delegate = AppDelegate(settingsLocation: settingsLocation)
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}

@MainActor
private func reportInstanceLockError(_ error: any Error) {
    reportStartupError("MacWheels couldn’t create or lock its instance file. \(error.localizedDescription)")
}

@MainActor
private func reportStartupError(_ message: String) {
    let alert = NSAlert()
    alert.messageText = "MacWheels couldn’t start"
    alert.informativeText = message
    NSApp.activate()
    alert.runModal()
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--check-launch" {
    guard let pid = pid_t(CommandLine.arguments[2]), pid > 0, LaunchReadiness.isReady(pid) else { exit(EXIT_FAILURE) }
    exit(EXIT_SUCCESS)
}
runMacWheels()
