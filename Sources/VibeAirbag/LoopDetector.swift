import CryptoKit
import Foundation

/// Decides when edits to a file have stopped being work and become a loop.
///
/// A raw "edits per minute" limit can't tell a busy refactor (many edits, each one moving forward)
/// from a stuck agent. Instead this looks at the file's *content* each time an agent is granted
/// the lock, which is the state the agent is about to change:
///
/// * **Oscillation**: the content returns to a version it had a moment ago (A→B→A→B). One
///   revert is normal ("try it, undo it"); `revisitLimit` of them inside `window` is a loop.
///   When different agents cause the revisits, they are reverting each other: a tug-of-war.
/// * **No progress**: `stallLimit` grants in a row on identical content. The agent keeps
///   trying an edit that doesn't land (e.g. a failing find-and-replace).
/// * **Runaway rate**: more than `rateLimit` requests per minute, whatever the content. This
///   is only a safety net, set far above any human-paced or normal agent work.
struct LoopDetector {
    struct Verdict: Equatable {
        enum Kind: Equatable { case oscillation, tugOfWar, stall, rate }
        let kind: Kind
        /// English, for the HTTP API and the agents.
        let reason: String
        var file = ""
        var count = 0
        var agents: [String] = []

        /// The same reason in the app's language, for the UI and notifications.
        var localized: String {
            switch kind {
            case .oscillation: L("Edit loop on %@: it went back to an earlier version %@ times", file, String(count))
            case .tugOfWar: L("Tug-of-war on %@: %@ keep reverting each other (%@ reverts)", file, agents.joined(separator: " & "), String(count))
            case .stall: L("No progress on %@: %@ edit attempts in a row left it unchanged", file, String(count))
            case .rate: L("Runaway edits on %@: %@ edit requests in 60s", file, String(count))
            }
        }
    }

    var revisitLimit = 3
    var stallLimit = 6
    var rateLimit = 40
    var window: TimeInterval = 300

    private struct Sample {
        let hash: String
        let at: Date
        let agent: String
    }

    private var samples: [String: [Sample]] = [:]
    private var revisits: [String: [(at: Date, agents: Set<String>)]] = [:]
    private var stalls: [String: Int] = [:]
    private var requests: [String: [Date]] = [:]

    /// Called for every acquire request, before any waiting (runaway-rate check).
    mutating func noteRequest(path: String, now: Date = Date()) -> Verdict? {
        var stamps = (requests[path] ?? []).filter { now.timeIntervalSince($0) < 60 }
        stamps.append(now)
        requests[path] = stamps
        guard stamps.count > rateLimit else { return nil }
        return Verdict(kind: .rate, reason: "Runaway edits on \(Self.name(path)): \(stamps.count) edit requests in 60s",
                       file: Self.name(path), count: stamps.count)
    }

    /// Called when a lock is granted, with a hash of the file's content at that moment.
    mutating func noteState(path: String, hash: String, agent: String, now: Date = Date()) -> Verdict? {
        var history = (samples[path] ?? []).filter { now.timeIntervalSince($0.at) < window }
        defer {
            history.append(Sample(hash: hash, at: now, agent: agent))
            samples[path] = Array(history.suffix(40))
        }

        // Same content as the last grant: the previous edit changed nothing.
        if let last = history.last, last.hash == hash {
            let count = (stalls[path] ?? 1) + 1
            stalls[path] = count
            if count >= stallLimit {
                return Verdict(kind: .stall,
                               reason: "No progress on \(Self.name(path)): \(count) edit attempts in a row left it unchanged",
                               file: Self.name(path), count: count)
            }
            return nil
        }
        stalls[path] = 1

        // Back to an earlier version (not the immediately previous one).
        guard let earlier = history.dropLast().last(where: { $0.hash == hash }) else { return nil }
        // Who moved the file away from that version and who brought it back.
        let involved = Set(history.drop(while: { $0.at < earlier.at }).map(\.agent)).union([agent])
        var events = (revisits[path] ?? []).filter { now.timeIntervalSince($0.at) < window }
        events.append((now, involved))
        revisits[path] = events
        guard events.count >= revisitLimit else { return nil }

        let agents = events.reduce(into: Set<String>()) { $0.formUnion($1.agents) }
        if agents.count > 1 {
            let list = agents.sorted().joined(separator: " and ")
            return Verdict(kind: .tugOfWar,
                           reason: "Tug-of-war on \(Self.name(path)): \(list) keep reverting each other (\(events.count) reverts)",
                           file: Self.name(path), count: events.count, agents: agents.sorted())
        }
        return Verdict(kind: .oscillation,
                       reason: "Edit loop on \(Self.name(path)): it went back to an earlier version \(events.count) times",
                       file: Self.name(path), count: events.count)
    }

    mutating func reset() {
        samples.removeAll()
        revisits.removeAll()
        stalls.removeAll()
        requests.removeAll()
    }

    /// Drops history older than the window, so idle files don't accumulate.
    mutating func prune(now: Date = Date()) {
        samples = samples.compactMapValues { s in
            let kept = s.filter { now.timeIntervalSince($0.at) < window }
            return kept.isEmpty ? nil : kept
        }
        revisits = revisits.compactMapValues { e in
            let kept = e.filter { now.timeIntervalSince($0.at) < window }
            return kept.isEmpty ? nil : kept
        }
        requests = requests.compactMapValues { r in
            let kept = r.filter { now.timeIntervalSince($0) < 60 }
            return kept.isEmpty ? nil : kept
        }
        stalls = stalls.filter { samples[$0.key] != nil }
    }

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
}

enum ContentHasher {
    static let maxHashedSize = 32 * 1024 * 1024

    /// SHA-256 of the file's bytes. A missing file has its own stable state, so delete/recreate
    /// cycles count too. Huge or unreadable files get a value that never matches anything.
    static func hash(path: String) -> String {
        var st = stat()
        guard stat(path, &st) == 0 else { return "absent" }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return "special-\(UUID().uuidString)" }
        if st.st_size > maxHashedSize { return "large-\(UUID().uuidString)" }
        guard let data = FileManager.default.contents(atPath: path) else { return "unreadable-\(UUID().uuidString)" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
