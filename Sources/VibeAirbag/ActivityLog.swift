import AppKit
import Foundation
import Observation

/// A short, terminal-style history of what the airbag did, newest first.
struct ActivityEvent: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case grant = "GRANT", queue = "QUEUE", release = "RELEASE", expire = "EXPIRE"
        case timeout = "TIMEOUT", trip = "TRIP", reset = "RESET", snapshot = "SNAP", rewind = "REWIND"
    }

    let id = UUID()
    let at: Date
    let kind: Kind
    let agent: String
    let file: String
    let detail: String?
}

@MainActor
@Observable
final class ActivityLog {
    private(set) var events: [ActivityEvent] = []
    let capacity = 200

    func add(_ kind: ActivityEvent.Kind, agent: String, file: String, detail: String? = nil, at: Date = Date()) {
        events.insert(ActivityEvent(at: at, kind: kind, agent: agent, file: file, detail: detail), at: 0)
        if events.count > capacity { events.removeLast(events.count - capacity) }
    }

    func clear() { events.removeAll() }

    /// Plain-text dump for pasting into an issue or a chat with an agent.
    var plainText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return events.reversed().map { e in
            let pad = e.kind.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)
            return "\(f.string(from: e.at))  \(pad)\(e.agent)  \(e.file)" + (e.detail.map { "  (\($0))" } ?? "")
        }.joined(separator: "\n")
    }
}

/// Real brand logos (see AgentLogos.swift), cached as NSImages.
@MainActor
enum AgentLogo {
    private static var cache: [String: NSImage] = [:]

    static func image(_ key: String, size: CGFloat) -> NSImage? {
        let cacheKey = "\(key)@\(size)"
        if let hit = cache[cacheKey] { return hit }
        guard let entry = AgentLogoSVG.all[key], let img = NSImage(data: Data(entry.svg.utf8)) else { return nil }
        img.size = NSSize(width: size, height: size)
        img.isTemplate = entry.template
        cache[cacheKey] = img
        return img
    }
}

extension AgentKind {
    var logoKey: String {
        switch self {
        case .claudeCode: "claudeCode"
        case .codex: "codex"
        case .gemini: "gemini"
        case .antigravity: "antigravity"
        case .cursor: "cursor"
        case .windsurf: "windsurf"
        case .openClaw: "openClaw"
        case .qwenCode: "qwenCode"
        case .openCode: "openCode"
        case .devin: "devin"
        case .qoder: "qoder"
        }
    }
}

extension IntegrationTarget {
    var logoKey: String {
        switch self {
        case .antigravity: "antigravity"
        case .claudeCode: "claudeCode"
        case .qwenCode: "qwenCode"
        case .qoder: "qoder"
        case .devin: "devin"
        case .openCode: "openCode"
        case .cursor: "cursor"
        case .windsurf: "windsurf"
        case .geminiCLI: "gemini"
        case .codexCLI: "codex"
        }
    }

    /// Hooks can block an edit; MCP only works when the model chooses to call the tool.
    var isEnforced: Bool { [.claudeCode, .qwenCode, .qoder, .devin].contains(self) }
}

/// Best-effort agent name for a lock owner like "qwen-code:5ad71d67" or "agy:31877".
func logoKey(forAgentID agent: String) -> String? {
    let base = agent.split(separator: ":").first.map(String.init)?.lowercased() ?? agent.lowercased()
    switch base {
    case "claude-code", "claude": return "claudeCode"
    case "qwen-code", "qwen": return "qwenCode"
    case "codex": return "codex"
    case "gemini-cli", "gemini": return "gemini"
    case "agy", "agy-cli", "antigravity": return "antigravity"
    case "cursor": return "cursor"
    case "windsurf": return "windsurf"
    case "opencode": return "openCode"
    case "devin": return "devin"
    case "qoder": return "qoder"
    case "openclaw": return "openClaw"
    default: return nil
    }
}
