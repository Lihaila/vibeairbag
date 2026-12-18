import AppKit
import Foundation
import IOKit.pwr_mgt
import Observation
import UserNotifications

/// Holds a PreventUserIdleSystemSleep assertion while AI agents are running.
@MainActor
@Observable
final class KeepAwake {
    private(set) var isActive = false
    @ObservationIgnored private var assertionID: IOPMAssertionID = 0

    func set(_ active: Bool, reason: String) {
        guard active != isActive else { return }
        if active {
            var id: IOPMAssertionID = 0
            // kIOPMAssertionTypePreventUserIdleSystemSleep is a CFSTR macro Swift cannot import.
            let result = IOPMAssertionCreateWithName("PreventUserIdleSystemSleep" as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     reason as CFString, &id)
            if result == kIOReturnSuccess {
                assertionID = id
                isActive = true
                Log.info("KEEP-AWAKE on (\(reason))")
            } else {
                Log.info("KEEP-AWAKE failed: IOReturn \(result)")
            }
        } else {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
            isActive = false
            Log.info("KEEP-AWAKE off")
        }
    }
}

/// Native notifications when running as a bundled app; `osascript` fallback for `swift run`
/// (UNUserNotificationCenter throws when the process has no bundle).
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let enabled: Bool
    private let bundled: Bool

    init(enabled: Bool) {
        self.enabled = enabled
        self.bundled = Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
        super.init()
        if enabled && bundled {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func post(title: String, body: String) {
        guard enabled else { return }
        if bundled {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        } else {
            let script = "display notification \(Self.quote(body)) with title \(Self.quote(title)) sound name \"Basso\""
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            task.arguments = ["-e", script]
            try? task.run()
        }
    }

    private static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// Copies the helper scripts to a stable, user-owned location that agent configs can point at,
/// so moving or rebuilding the app never breaks an installed integration.
enum ScriptInstaller {
    static let hookName = "vibe-airbag-hook.sh"
    static let mcpName = "vibe-airbag-mcp.py"

    struct Installed: Sendable {
        let hook: URL
        let mcp: URL
        let error: String?
    }

    static func install(into binDir: URL) -> Installed {
        let fm = FileManager.default
        var problems: [String] = []
        try? fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        for name in [hookName, mcpName] {
            guard let source = locate(name) else {
                problems.append("\(name) not found in app resources")
                continue
            }
            let target = binDir.appendingPathComponent(name)
            do {
                let new = try Data(contentsOf: source)
                if (try? Data(contentsOf: target)) != new {
                    try new.write(to: target, options: .atomic)
                }
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
            } catch {
                problems.append("\(name): \(error.localizedDescription)")
            }
        }
        return Installed(hook: binDir.appendingPathComponent(hookName),
                         mcp: binDir.appendingPathComponent(mcpName),
                         error: problems.isEmpty ? nil : problems.joined(separator: "; "))
    }

    /// App bundle Resources first, then the package's Scripts/ folder (for `swift run`).
    private static func locate(_ name: String) -> URL? {
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL { candidates.append(res.appendingPathComponent(name)) }
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        candidates.append(packageRoot.appendingPathComponent("Scripts").appendingPathComponent(name))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func pythonInterpreter() -> String {
        ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
    }
}
