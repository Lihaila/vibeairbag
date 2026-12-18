import Foundation
import Observation

enum IntegrationTarget: String, CaseIterable, Identifiable, Sendable {
    case antigravity, claudeCode, qwenCode, qoder, devin, openCode, cursor, windsurf, geminiCLI, codexCLI

    var id: String { rawValue }

    var name: String {
        switch self {
        case .antigravity: "Antigravity (agy)"
        case .claudeCode: "Claude Code"
        case .qwenCode: "Qwen Code"
        case .qoder: "Qoder (IDE + CLI)"
        case .devin: "Devin CLI"
        case .openCode: "OpenCode"
        case .cursor: "Cursor"
        case .windsurf: "Windsurf"
        case .geminiCLI: "Gemini CLI"
        case .codexCLI: "Codex CLI"
        }
    }

    var method: String {
        switch self {
        case .claudeCode, .qwenCode, .qoder, .devin: L("PreToolUse / PostToolUse hooks")
        case .codexCLI: L("MCP server (config.toml)")
        default: L("MCP server")
        }
    }

    /// Name the lock server sees for this tool's agents.
    var agentName: String {
        switch self {
        case .antigravity: "agy"
        case .claudeCode: "claude-code"
        case .qwenCode: "qwen-code"
        case .qoder: "qoder"
        case .devin: "devin"
        case .openCode: "opencode"
        case .cursor: "cursor"
        case .windsurf: "windsurf"
        case .geminiCLI: "gemini-cli"
        case .codexCLI: "codex"
        }
    }

    /// VIBEAIRBAG_HOME exists for tests; NSHomeDirectory() ignores $HOME.
    private static let home = ProcessInfo.processInfo.environment["VIBEAIRBAG_HOME"] ?? NSHomeDirectory()
    private static func h(_ p: String) -> String { (home as NSString).appendingPathComponent(p) }

    var configCandidates: [String] {
        switch self {
        case .antigravity: [Self.h(".gemini/antigravity/mcp_config.json"), Self.h(".antigravity/mcp_config.json")]
        case .claudeCode: [Self.h(".claude/settings.json")]
        case .qwenCode: [Self.h(".qwen/settings.json")]
        case .qoder: [Self.h(".qoder/settings.json")]
        case .devin: [Self.h(".config/devin/config.json")]
        case .openCode: [Self.h(".config/opencode/opencode.json"), Self.h(".config/opencode/opencode.jsonc")]
        case .cursor: [Self.h(".cursor/mcp.json")]
        case .windsurf: [Self.h(".codeium/windsurf/mcp_config.json")]
        case .geminiCLI: [Self.h(".gemini/settings.json")]
        case .codexCLI: [Self.h(".codex/config.toml")]
        }
    }

    /// Evidence the tool is installed even if its config file does not exist yet.
    var installMarkers: [String] {
        switch self {
        case .antigravity: [Self.h(".gemini/antigravity"), "/Applications/Antigravity.app", Self.h("Applications/Antigravity.app")]
        case .claudeCode: [Self.h(".claude")]
        case .qwenCode: [Self.h(".qwen/settings.json"), Self.h(".local/lib/qwen-code"), "/opt/homebrew/bin/qwen", "/usr/local/bin/qwen"]
        case .qoder: [Self.h(".qoder"), "/Applications/Qoder.app", Self.h("Applications/Qoder.app")]
        case .devin: [Self.h(".config/devin"), Self.h(".local/bin/devin"), "/Applications/Devin.app"]
        case .openCode: [Self.h(".config/opencode"), Self.h(".opencode"), "/opt/homebrew/bin/opencode", "/Applications/OpenCode.app"]
        case .cursor: [Self.h(".cursor"), "/Applications/Cursor.app"]
        case .windsurf: [Self.h(".codeium/windsurf"), "/Applications/Windsurf.app"]
        case .geminiCLI: [Self.h(".gemini/settings.json"), "/opt/homebrew/bin/gemini", "/usr/local/bin/gemini"]
        case .codexCLI: [Self.h(".codex")]
        }
    }
}

/// One-click, reversible wiring of VibeAirbag into each agent's config.
/// Every write is preceded by a timestamped backup in ~/Library/Application Support/VibeAirbag/Backups.
@MainActor
@Observable
final class Integrator {
    struct Status: Sendable, Equatable {
        var installed = false
        var enabled = false
        var configPath = ""
        var error: String?
    }

    static let serverKey = "vibe-airbag"
    private static let tomlBegin = "# >>> vibe-airbag (managed by VibeAirbag) >>>"
    private static let tomlEnd = "# <<< vibe-airbag <<<"

    private(set) var statuses: [IntegrationTarget: Status] = [:]
    private(set) var lastBackup: String?

    private let scripts: ScriptInstaller.Installed
    private let backupsDir: URL
    init(scripts: ScriptInstaller.Installed, backupsDir: URL) {
        self.scripts = scripts
        self.backupsDir = backupsDir
        refresh()
    }

    func status(_ t: IntegrationTarget) -> Status { statuses[t] ?? Status() }

    func refresh() {
        let fm = FileManager.default
        for target in IntegrationTarget.allCases {
            var s = Status()
            let path = Self.configPath(for: target)
            s.configPath = path
            s.installed = fm.fileExists(atPath: path) || target.installMarkers.contains { fm.fileExists(atPath: $0) }
            s.error = statuses[target]?.error
            do { s.enabled = try isEnabled(target, path: path) } catch { s.error = error.localizedDescription }
            statuses[target] = s
        }
    }

    func setEnabled(_ target: IntegrationTarget, _ on: Bool) {
        let path = Self.configPath(for: target)
        do {
            switch target {
            case .claudeCode, .qwenCode, .qoder, .devin:
                try updateJSON(path: path, target: target) {
                    Self.applyToolHooks(&$0, on: on, matcher: Self.hookMatcher(target)) { self.hookCommand($0, agent: target.agentName) }
                }
            case .codexCLI: try updateCodexTOML(path: path, on: on)
            case .openCode: try updateJSON(path: path, target: target) { self.applyOpenCode(&$0, on: on) }
            default: try updateJSON(path: path, target: target) { self.applyMCP(&$0, on: on, target: target) }
            }
            statuses[target]?.error = nil
            Log.info("SETUP \(target.name) \(on ? "enabled" : "disabled") in \(path)")
        } catch {
            statuses[target]?.error = error.localizedDescription
            Log.info("SETUP-ERROR \(target.name): \(error)")
        }
        refresh()
    }

    // MARK: Paths & commands

    static func configPath(for target: IntegrationTarget) -> String {
        let fm = FileManager.default
        let c = target.configCandidates
        return c.first { fm.fileExists(atPath: $0) }
            ?? c.first { fm.fileExists(atPath: ($0 as NSString).deletingLastPathComponent) }
            ?? c[0]
    }

    private func hookCommand(_ mode: String, agent: String) -> String {
        "'\(scripts.hook.path)' \(mode) --agent \(agent)"
    }

    // MARK: Detection

    private func isEnabled(_ target: IntegrationTarget, path: String) throws -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        if target == .codexCLI {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            return text.contains("[mcp_servers.\(Self.serverKey)]") || text.contains("[mcp_servers.\"\(Self.serverKey)\"]")
        }
        let root = try Self.readJSON(path)
        if target == .openCode {
            let mcp = root["mcp"] as? [String: Any] ?? [:]
            return (mcp["servers"] as? [String: Any])?[Self.serverKey] != nil || mcp[Self.serverKey] != nil
        }
        if [.claudeCode, .qwenCode, .qoder, .devin].contains(target) {
            let hooks = root["hooks"] as? [String: Any] ?? [:]
            let pre = hooks["PreToolUse"] as? [[String: Any]] ?? []
            return pre.contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String)?.contains(ScriptInstaller.hookName) == true }
            }
        }
        return (root["mcpServers"] as? [String: Any])?[Self.serverKey] != nil
    }

    // MARK: JSON configs

    private static func readJSON(_ path: String) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: path) else { return [:] }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IntegrationError.unparsable(path)
        }
        return obj
    }

    private func updateJSON(path: String, target: IntegrationTarget, _ mutate: (inout [String: Any]) -> Void) throws {
        var root = try Self.readJSON(path)
        mutate(&root)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try writeWithBackup(path: path, target: target, data: data + Data("\n".utf8))
    }

    private func applyMCP(_ root: inout [String: Any], on: Bool, target: IntegrationTarget) {
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        if on {
            servers[Self.serverKey] = [
                "command": ScriptInstaller.pythonInterpreter(),
                "args": [scripts.mcp.path],
                "env": ["VIBEAIRBAG_AGENT": target.agentName],
            ] as [String: Any]
        } else {
            servers[Self.serverKey] = nil
        }
        root["mcpServers"] = servers
    }

    /// Claude Code's file-writing tools, and Qwen Code's (which reads `a|b|c` as exact names).
    /// Each tool's file-writing tool names. Qoder and Devin take Claude-style regexes; Qwen reads
    /// `a|b|c` as exact names.
    static func hookMatcher(_ target: IntegrationTarget) -> String {
        switch target {
        case .qwenCode: "edit|write_file|notebook_edit"
        case .qoder: "^(Edit|Write|MultiEdit|NotebookEdit)$"
        case .devin: "^(edit|write|apply_patch|notebook_edit)$"
        default: "Edit|Write|MultiEdit|NotebookEdit"
        }
    }

    /// OpenCode: current releases use `mcp.servers.<name>` (V2); older ones `mcp.<name>` (V1) with
    /// `enabled`. Follow whichever layout the file already uses; default to V2.
    private func applyOpenCode(_ root: inout [String: Any], on: Bool) {
        var mcp = root["mcp"] as? [String: Any] ?? [:]
        let isV1 = mcp["servers"] == nil && mcp.contains { $0.key != Self.serverKey && ($0.value as? [String: Any])?["type"] != nil }
        var entry: [String: Any] = [
            "type": "local",
            "command": [ScriptInstaller.pythonInterpreter(), scripts.mcp.path],
            "environment": ["VIBEAIRBAG_AGENT": "opencode"],
        ]
        if isV1 {
            entry["enabled"] = true
            mcp[Self.serverKey] = on ? entry : nil
        } else {
            mcp[Self.serverKey] = nil
            var servers = mcp["servers"] as? [String: Any] ?? [:]
            servers[Self.serverKey] = on ? entry : nil
            mcp["servers"] = servers.isEmpty ? nil : servers
        }
        root["mcp"] = mcp.isEmpty ? nil : mcp
    }

    /// Claude Code and Qwen Code share the same hooks schema.
    private static func applyToolHooks(_ root: inout [String: Any], on: Bool, matcher: String, command: (String) -> String) {
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        // PostToolUseFailure: a failed edit must not leave its lock behind until it expires.
        for (event, mode) in [("PreToolUse", "pre"), ("PostToolUse", "post"), ("PostToolUseFailure", "post")] {
            var groups = hooks[event] as? [[String: Any]] ?? []
            // Remove any previous VibeAirbag entry (also how "off" works).
            groups = groups.compactMap { group in
                var g = group
                let kept = (g["hooks"] as? [[String: Any]] ?? []).filter {
                    ($0["command"] as? String)?.contains(ScriptInstaller.hookName) != true
                }
                if kept.isEmpty && g["hooks"] != nil { return nil }
                g["hooks"] = kept
                return g
            }
            if on {
                groups.append([
                    "matcher": matcher,
                    "hooks": [["type": "command", "command": command(mode), "timeout": mode == "pre" ? 120 : 15] as [String: Any]],
                ])
            }
            hooks[event] = groups.isEmpty ? nil : groups
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks
    }

    // MARK: Codex TOML (marker-delimited block, so removal never touches user content)

    private func updateCodexTOML(path: String, on: Bool) throws {
        var text = FileManager.default.fileExists(atPath: path) ? try String(contentsOfFile: path, encoding: .utf8) : ""
        if let begin = text.range(of: Self.tomlBegin), let end = text.range(of: Self.tomlEnd, range: begin.upperBound..<text.endIndex) {
            var lower = begin.lowerBound
            if lower > text.startIndex, text[text.index(before: lower)] == "\n" { lower = text.index(before: lower) }
            text.removeSubrange(lower..<end.upperBound)
        }
        if on {
            func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += """

            \(Self.tomlBegin)
            [mcp_servers.\(Self.serverKey)]
            command = \(q(ScriptInstaller.pythonInterpreter()))
            args = [\(q(scripts.mcp.path))]
            env = { VIBEAIRBAG_AGENT = "codex" }
            \(Self.tomlEnd)

            """
        }
        try writeWithBackup(path: path, target: .codexCLI, data: Data(text.utf8))
    }

    // MARK: Writing

    private func writeWithBackup(path: String, target: IntegrationTarget, data: Data) throws {
        let fm = FileManager.default
        var permissions: Any?
        if fm.fileExists(atPath: path) {
            try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmmss"
            let backup = backupsDir.appendingPathComponent("\(target.rawValue)-\(f.string(from: Date()))-\((path as NSString).lastPathComponent)")
            try? fm.removeItem(at: backup)
            try fm.copyItem(atPath: path, toPath: backup.path)
            lastBackup = backup.path
            permissions = try? fm.attributesOfItem(atPath: path)[.posixPermissions]
        } else {
            try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        }
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        if let permissions { try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: path) }
    }
}

enum IntegrationError: LocalizedError {
    case unparsable(String)

    var errorDescription: String? {
        switch self {
        case .unparsable(let path): L("%@ is not plain JSON (comments?). Left untouched.", displayPath(path))
        }
    }
}
