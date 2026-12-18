import Foundation

/// Runtime options. Defaults match the shipping app; flags exist for tests.
///
///     --headless          run the lock server + engine without any UI
///     --port N            listen on exactly this port (env VIBEAIRBAG_PORT). Without it the
///                         app prefers 49152 and falls back to 49153… if that is taken
///                         (macOS's rapportd often holds 49152).
///     --preferred-port N  like the default behaviour, but starting the search at N
///     --lock-ttl S        lock auto-expiry in seconds (default 60)
///     --data-dir PATH     data root (default ~/Library/Application Support/VibeAirbag,
///                         env VIBEAIRBAG_DATA_DIR)
///     --no-notify         suppress native notifications (env VIBEAIRBAG_NO_NOTIFY=1)
struct LaunchOptions: Sendable {
    static let defaultPort: UInt16 = 49152

    var headless = false
    var port: UInt16 = LaunchOptions.defaultPort
    var portIsExplicit = false
    var lockTTL: TimeInterval = 60
    var dataDir: URL
    var notificationsEnabled = true

    static func parse(_ args: [String], env: [String: String]) -> LaunchOptions {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var o = LaunchOptions(dataDir: appSupport.appendingPathComponent("VibeAirbag", isDirectory: true))
        if let p = env["VIBEAIRBAG_PORT"].flatMap(UInt16.init) { o.port = p; o.portIsExplicit = true }
        if let d = env["VIBEAIRBAG_DATA_DIR"], !d.isEmpty { o.dataDir = URL(fileURLWithPath: d, isDirectory: true) }
        if env["VIBEAIRBAG_NO_NOTIFY"] == "1" { o.notificationsEnabled = false }

        var i = 1
        func next() -> String? { i += 1; return i < args.count ? args[i] : nil }
        while i < args.count {
            switch args[i] {
            case "--headless": o.headless = true
            case "--no-notify": o.notificationsEnabled = false
            case "--port": if let v = next().flatMap(UInt16.init) { o.port = v; o.portIsExplicit = true }
            case "--preferred-port": if let v = next().flatMap(UInt16.init) { o.port = v; o.portIsExplicit = false }
            case "--lock-ttl": if let v = next().flatMap(Double.init), v > 0 { o.lockTTL = v }
            case "--data-dir": if let v = next() { o.dataDir = URL(fileURLWithPath: v, isDirectory: true) }
            default: break
            }
            i += 1
        }
        return o
    }

    var snapshotsDir: URL { dataDir.appendingPathComponent("Snapshots", isDirectory: true) }
    var backupsDir: URL { dataDir.appendingPathComponent("Backups", isDirectory: true) }
    var binDir: URL { dataDir.appendingPathComponent("bin", isDirectory: true) }
    /// The port actually bound, read by the hook and MCP scripts.
    var portFile: URL { dataDir.appendingPathComponent("port") }

    var candidatePorts: [UInt16] {
        portIsExplicit ? [port] : (0..<16).compactMap { UInt16(exactly: Int(port) + $0) }
    }
}

enum Airbag {
    static let version = "1.0.0"
    /// Default and maximum time an /acquire request may wait in the queue.
    static let defaultWait: TimeInterval = 90
    static let maxWait: TimeInterval = 600
    static let snapshotsKept = 100

    static let safetyPrompt = """
    ## File-lock protocol (VibeAirbag)
    Several AI coding agents may be editing this machine's files at the same time.
    - Before you create, edit, or delete ANY file, call the `acquire_file_lock` tool with the file's absolute path and wait until it returns GRANTED.
    - Call `release_file_lock` for that path as soon as you finish writing it. Never hold a lock while thinking or waiting for the user.
    - Never edit a file you have not locked.
    - If a lock call returns TRIPPED ("Airbag Deployed"), stop editing immediately: you may be stuck in an edit loop. Summarize what you were doing and ask the user to review.
    """
}

enum Log {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func info(_ message: String) {
        let line = "[VibeAirbag \(formatter.string(from: Date()))] \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}

/// Canonical form used as the lock key, so `/tmp/x`, `/private/tmp/x` and `./x` collide correctly.
func canonicalPath(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let expanded = (trimmed as NSString).expandingTildeInPath
    guard expanded.hasPrefix("/") else { return nil }
    // The key must not depend on whether the file exists yet: an agent locks a new file before
    // creating it and releases it after. Foundation's resolvingSymlinksInPath() resolves only
    // existing paths (and strips "/private" when it does), so instead realpath(3) the nearest
    // existing ancestor and re-append the missing tail.
    var existing = (expanded as NSString).standardizingPath
    var tail: [String] = []
    while existing != "/" && !FileManager.default.fileExists(atPath: existing) {
        tail.insert((existing as NSString).lastPathComponent, at: 0)
        existing = (existing as NSString).deletingLastPathComponent
    }
    var base = existing
    if let resolved = realpath(existing, nil) {
        base = String(cString: resolved)
        free(resolved)
    }
    return tail.reduce(base) { ($0 as NSString).appendingPathComponent($1) }
}

/// Prefix rewrites for display only (the demo renderer shows its /tmp project as ~/code).
nonisolated(unsafe) var displayPathAliases: [(from: String, to: String)] = []

func displayPath(_ path: String) -> String {
    for alias in displayPathAliases where path.hasPrefix(alias.from) {
        return alias.to + path.dropFirst(alias.from.count)
    }
    let home = NSHomeDirectory()
    return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
}
