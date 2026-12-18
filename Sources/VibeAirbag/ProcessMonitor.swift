import Darwin
import Foundation
import Observation

enum AgentKind: String, Sendable, CaseIterable {
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case gemini = "Gemini CLI"
    case antigravity = "Antigravity"
    case cursor = "Cursor"
    case windsurf = "Windsurf"
    case openClaw = "OpenClaw"
    case qwenCode = "Qwen Code"
    case openCode = "OpenCode"
    case devin = "Devin"
    case qoder = "Qoder"

    var symbol: String {
        switch self {
        case .claudeCode: "asterisk"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .gemini: "sparkle"
        case .antigravity: "arrow.up.circle"
        case .cursor: "cursorarrow.rays"
        case .windsurf: "wind"
        case .openClaw: "pawprint"
        case .qwenCode: "q.circle"
        case .openCode: "terminal"
        case .devin: "d.circle"
        case .qoder: "q.square"
        }
    }
}

struct AgentProcess: Identifiable, Sendable, Equatable {
    var id: pid_t { pid }
    let pid: pid_t
    let kind: AgentKind
    let executable: String
    let cwd: String?
    let isStopped: Bool
    var startedAt: Date? = nil
    var gitBranch: String? = nil
}

enum PanicAction: Sendable {
    case pause, resume, kill

    var signal: Int32 {
        switch self {
        case .pause: SIGSTOP
        case .resume: SIGCONT
        case .kill: SIGKILL
        }
    }
}

/// Reads the process table with libproc / sysctl. No shelling out to `ps`.
enum ProcessScanner {
    struct Entry: Sendable {
        let pid: pid_t
        let ppid: pid_t
        let isStopped: Bool
        let path: String
        var startedAt: Date? = nil
    }

    private static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3"]

    static func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 128)
        let n = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard n > 0 else { return [] }
        return pids.prefix(Int(n)).filter { $0 > 0 }
    }

    /// Processes owned by the current user (the only ones we could signal anyway).
    static func userProcesses() -> [Entry] {
        let me = getuid()
        var result: [Entry] = []
        var pathBuf = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in allPIDs() {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == me else { continue }
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let path = len > 0 ? String(decoding: pathBuf.prefix(Int(len)), as: UTF8.self) : ""
            // pbi_status SSTOP == 4: stopped by a signal (our Pause).
            let started = Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
            result.append(Entry(pid: pid, ppid: pid_t(info.pbi_ppid), isStopped: info.pbi_status == 4, path: path, startedAt: started))
        }
        return result
    }

    static func scanAgents() -> (agents: [AgentProcess], table: [Entry]) {
        let table = userProcesses()
        let own = getpid()
        var matched: [pid_t: (Entry, AgentKind)] = [:]
        for entry in table where entry.pid != own {
            if let kind = classify(entry) { matched[entry.pid] = (entry, kind) }
        }
        // Collapse wrappers: a node shim that spawns the native binary shows up once.
        var agents: [AgentProcess] = []
        for (_, (entry, kind)) in matched {
            if let parent = matched[entry.ppid], parent.1 == kind { continue }
            let cwd = workingDirectory(of: entry.pid)
            agents.append(AgentProcess(pid: entry.pid, kind: kind, executable: entry.path, cwd: cwd,
                                       isStopped: entry.isStopped, startedAt: entry.startedAt,
                                       gitBranch: cwd.flatMap(gitBranch(at:))))
        }
        agents.sort { ($0.kind.rawValue, $0.pid) < ($1.kind.rawValue, $1.pid) }
        return (agents, table)
    }

    static func classify(_ entry: Entry) -> AgentKind? {
        let path = entry.path.lowercased()
        guard !path.isEmpty else { return nil }
        let base = (path as NSString).lastPathComponent

        // Never count helpers, extensions, system services or chat-only desktop apps.
        let excluded = ["helper", "crashpad", ".appex/", ".xpc/", "/system/", "/usr/libexec/",
                        "/claude.app/contents/macos/", "/gemini.app/", "/vibeairbag.app/"]
        if excluded.contains(where: path.contains) { return nil }

        var kind: AgentKind?
        if path.contains("/antigravity.app/contents/macos/") || base == "agy" || base == "antigravity" {
            kind = .antigravity
        } else if path.contains("/cursor.app/contents/macos/") || base == "cursor-agent" {
            kind = .cursor
        } else if path.contains("/windsurf.app/contents/macos/") {
            kind = .windsurf
        } else if base == "claude" || path.contains("/claude/versions/") || path.contains("/claude-code/") {
            kind = .claudeCode
        } else if base == "codex" || base.hasPrefix("codex-") || path.contains("/codex.app/contents/macos/") {
            kind = .codex
        } else if base == "gemini" {
            kind = .gemini
        } else if path.contains("/opencode.app/contents/macos/") || base == "opencode" || path.contains("/.opencode/bin/") {
            kind = .openCode
        } else if path.contains("/devin.app/contents/macos/") || base == "devin" || path.contains("/devin/versions/") {
            kind = .devin
        } else if path.contains("/qoder.app/contents/macos/") || base == "qodercli" || base == "qoder" {
            kind = .qoder
        } else if base == "qwen" || path.contains("/qwen-code/bin/") {
            kind = .qwenCode
        } else if base.contains("openclaw") {
            kind = .openClaw
        } else if interpreters.contains(base) || base.hasPrefix("python3") {
            kind = classifyScript(arguments(of: entry.pid))
        }
        guard let kind else { return nil }

        // `claude --chrome-native-host`, browser-use native hosts, `mcp serve` and friends are
        // plumbing, not sessions.
        do {
            let args = arguments(of: entry.pid).dropFirst().joined(separator: " ").lowercased()
            if args.contains("native-host") || args.hasPrefix("mcp ") || args.contains("mcp serve") || args.hasPrefix("mcp-server") {
                return nil
            }
        }
        return kind
    }

    private static func classifyScript(_ args: [String]) -> AgentKind? {
        let script = args.dropFirst().prefix(3).joined(separator: " ").lowercased()
        if script.isEmpty || script.contains("vibe-airbag") { return nil }
        if script.contains("@anthropic-ai/claude-code") { return .claudeCode }
        if script.contains("@openai/codex") { return .codex }
        if script.contains("@google/gemini-cli") || script.contains("/gemini-cli/") { return .gemini }
        if script.contains("openclaw") { return .openClaw }
        if script.contains("@qwen-code/") || script.contains("/qwen-code/") { return .qwenCode }
        if script.contains("opencode-ai") || script.contains("/opencode/bin/") { return .openCode }
        if script.contains("@qoder-ai/") || script.contains("qodercli") { return .qoder }
        if let first = args.dropFirst().first {
            switch (first as NSString).lastPathComponent.lowercased() {
            case "claude": return .claudeCode
            case "codex": return .codex
            case "gemini": return .gemini
            case "agy": return .antigravity
            case "qwen": return .qwenCode
            case "opencode": return .openCode
            case "devin": return .devin
            case "qodercli": return .qoder
            default: break
            }
        }
        return nil
    }

    /// argv via KERN_PROCARGS2: [argc][exec path\0][padding \0...][argv0\0argv1\0...]
    static func arguments(of pid: pid_t) -> [String] {
        var argmax: Int32 = 0
        var size = MemoryLayout<Int32>.size
        var mibMax: [Int32] = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&mibMax, 2, &argmax, &size, nil, 0) == 0, argmax > 0 else { return [] }

        var buffer = [UInt8](repeating: 0, count: Int(argmax))
        var length = buffer.count
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&mib, 3, &buffer, &length, nil, 0) == 0, length > MemoryLayout<Int32>.size else { return [] }

        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < length, buffer[index] != 0 { index += 1 }   // exec path
        while index < length, buffer[index] == 0 { index += 1 }   // padding

        var args: [String] = []
        while index < length, args.count < Int(argc) {
            let start = index
            while index < length, buffer[index] != 0 { index += 1 }
            args.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return args
    }

    /// Reads .git/HEAD walking up from `dir` (handles worktrees, where .git is a file).
    static func gitBranch(at dir: String) -> String? {
        var current = dir
        let fm = FileManager.default
        while current != "/" && !current.isEmpty {
            let dotGit = (current as NSString).appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dotGit, isDirectory: &isDir) {
                var gitDir = dotGit
                if !isDir.boolValue, let text = try? String(contentsOfFile: dotGit, encoding: .utf8),
                   let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) {
                    let raw = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                    gitDir = raw.hasPrefix("/") ? raw : (current as NSString).appendingPathComponent(raw)
                }
                guard let head = try? String(contentsOfFile: (gitDir as NSString).appendingPathComponent("HEAD"), encoding: .utf8)
                else { return nil }
                let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("ref: refs/heads/") { return String(trimmed.dropFirst("ref: refs/heads/".count)) }
                return String(trimmed.prefix(7))   // detached HEAD
            }
            current = (current as NSString).deletingLastPathComponent
        }
        return nil
    }

    static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw -> String in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty || path == "/" ? nil : path
    }
}

/// Polls the process table every 2 s and exposes the live AI-agent list.
@MainActor
@Observable
final class ProcessMonitor {
    private(set) var agents: [AgentProcess] = []
    private(set) var lastScan: Date?
    /// Set by the demo renderer: fixed agents, no scanning.
    @ObservationIgnored private var frozen = false

    func showDemoAgents(_ list: [AgentProcess]) {
        frozen = true
        loop?.cancel()
        agents = list
        onChange?(list)
    }
    @ObservationIgnored var onChange: (([AgentProcess]) -> Void)?
    @ObservationIgnored private var loop: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func refresh() async {
        if frozen { return }
        let found = await Task.detached(priority: .utility) { ProcessScanner.scanAgents().agents }.value
        if frozen { return }   // demo agents were set while this scan ran
        lastScan = Date()
        if found != agents {
            agents = found
            onChange?(found)
        }
    }

    /// Signals the agent and every descendant (tool shells, language servers, child agents).
    func perform(_ action: PanicAction, on agent: AgentProcess) async {
        let pid = agent.pid
        await Task.detached(priority: .userInitiated) {
            let table = ProcessScanner.userProcesses()
            var children: [pid_t: [pid_t]] = [:]
            for entry in table { children[entry.ppid, default: []].append(entry.pid) }
            var tree: [pid_t] = [pid]
            var cursor = 0
            while cursor < tree.count {
                tree.append(contentsOf: children[tree[cursor]] ?? [])
                cursor += 1
            }
            // Stop/kill the parent first so it cannot react to its children; resume children first.
            let ordered = action == .resume ? Array(tree.reversed()) : tree
            for target in ordered { _ = Darwin.kill(target, action.signal) }
            Log.info("PANIC \(action) pid \(pid) (+\(tree.count - 1) descendants)")
        }.value
        await refresh()
    }
}
