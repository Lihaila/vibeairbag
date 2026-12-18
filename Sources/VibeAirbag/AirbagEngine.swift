import Foundation
import Observation

enum AcquireOutcome: Sendable, Equatable {
    case granted(waited: TimeInterval, reentrant: Bool)
    case tripped(reason: String)
    case timeout(holder: String)
    case cancelled
}

enum ReleaseOutcome: Sendable, Equatable {
    case released
    case notLocked
    case notOwner(holder: String)
}

/// The cross-tool file mutex and the loop circuit breaker.
///
/// Everything runs on the main actor: each operation is a few dictionary updates, and keeping
/// the state single-threaded makes the queue hand-off (release → wake the next waiter) race-free.
@MainActor
@Observable
final class AirbagEngine {
    struct FileLock: Identifiable, Sendable {
        var id: String { path }
        let path: String
        var agent: String
        /// Agent session id when the client sends one. Two hooks of the same session (e.g. Devin
        /// also running Claude Code's hooks) share the lock instead of blocking on themselves.
        var session: String?
        var acquiredAt: Date
        var expiresAt: Date
    }

    struct QueuedRequest: Identifiable, Sendable {
        let id: UUID
        let path: String
        let agent: String
        let session: String?
        let since: Date
    }

    private struct Waiter {
        let request: QueuedRequest
        let continuation: CheckedContinuation<AcquireOutcome, Never>
    }

    let lockTTL: TimeInterval

    private(set) var locks: [String: FileLock] = [:]
    private var waiters: [String: [Waiter]] = [:]
    private(set) var conflictsBlocked = 0
    private(set) var locksGranted = 0
    private(set) var locksExpired = 0
    private(set) var isTripped = false
    private(set) var tripReason: String?
    private(set) var trippedFile: String?
    private(set) var trippedAt: Date?

    @ObservationIgnored private var detector = LoopDetector()
    private(set) var tripKind: LoopDetector.Verdict.Kind?
    private(set) var tripVerdict: LoopDetector.Verdict?

    /// Trip reason in the app's language (the English one goes to the API).
    var tripReasonLocalized: String? { tripVerdict?.localized ?? tripReason }
    /// Tickets whose HTTP client disconnected before we got to queue them.
    @ObservationIgnored private var abandonedTickets: [UUID: Date] = [:]
    @ObservationIgnored var onTrip: ((_ path: String, _ reason: String) -> Void)?
    @ObservationIgnored var onEvent: ((_ kind: ActivityEvent.Kind, _ agent: String, _ path: String, _ detail: String?) -> Void)?

    init(lockTTL: TimeInterval) {
        self.lockTTL = lockTTL
    }

    var queue: [QueuedRequest] {
        waiters.values.flatMap { $0.map(\.request) }.sorted { $0.since < $1.since }
    }

    var isQueuing: Bool { waiters.values.contains { !$0.isEmpty } }

    var sortedLocks: [FileLock] { locks.values.sorted { $0.acquiredAt < $1.acquiredAt } }

    // MARK: Acquire / release

    private static func owns(_ lock: FileLock, agent: String, session: String?) -> Bool {
        lock.agent == agent || (session != nil && session == lock.session)
    }

    func acquire(agent: String, session: String? = nil, path: String, timeout: TimeInterval, ticket: UUID = UUID()) async -> AcquireOutcome {
        if abandonedTickets.removeValue(forKey: ticket) != nil { return .cancelled }
        if isTripped { return .tripped(reason: tripReason ?? "Airbag deployed") }

        if let verdict = detector.noteRequest(path: path) {
            trip(path: path, verdict: verdict)
            return .tripped(reason: verdict.reason)
        }

        sweepExpired()

        if let held = locks[path], !Self.owns(held, agent: agent, session: session) {
            conflictsBlocked += 1
            Log.info("CONFLICT \(agent) queued on \(path) (held by \(held.agent))")
            onEvent?(.queue, agent, path, L("held by %@", held.agent))
            let request = QueuedRequest(id: ticket, path: path, agent: agent, session: session, since: Date())
            let outcome = await withCheckedContinuation { (cont: CheckedContinuation<AcquireOutcome, Never>) in
                waiters[path, default: []].append(Waiter(request: request, continuation: cont))
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(timeout))
                    self?.timeOutWaiter(ticket: ticket, path: path)
                }
            }
            return outcome
        }

        let reentrant = locks[path] != nil
        grant(path: path, agent: agent, session: session)
        return .granted(waited: 0, reentrant: reentrant)
    }

    @discardableResult
    func release(path: String, agent: String?, session: String? = nil) -> ReleaseOutcome {
        guard let held = locks[path] else { return .notLocked }
        if let agent, !agent.isEmpty, !Self.owns(held, agent: agent, session: session) { return .notOwner(holder: held.agent) }
        locks[path] = nil
        Log.info("RELEASE \(held.agent) \(path)")
        onEvent?(.release, held.agent, path, nil)
        handOff(path: path)
        return .released
    }

    /// Called when an HTTP client hangs up while it may still be queued.
    func cancel(ticket: UUID) {
        for (path, list) in waiters {
            if let idx = list.firstIndex(where: { $0.request.id == ticket }) {
                let waiter = list[idx]
                waiters[path]?.remove(at: idx)
                if waiters[path]?.isEmpty == true { waiters[path] = nil }
                waiter.continuation.resume(returning: .cancelled)
                Log.info("CANCEL \(waiter.request.agent) left the queue for \(path)")
                return
            }
        }
        abandonedTickets[ticket] = Date()
    }

    /// Clears the breaker. Edit history is cleared too, otherwise the next acquire would re-trip.
    func reset() {
        isTripped = false
        tripReason = nil
        trippedFile = nil
        trippedAt = nil
        tripKind = nil
        tripVerdict = nil
        detector.reset()
        Log.info("RESET airbag re-armed")
        onEvent?(.reset, L("you"), L("airbag re-armed"), nil)
    }

    /// Releases locks whose holder never released them (crashed agent, denied tool call...).
    func sweepExpired(now: Date = Date()) {
        for lock in locks.values where lock.expiresAt <= now {
            locks[lock.path] = nil
            locksExpired += 1
            Log.info("EXPIRE \(lock.agent) \(lock.path) after \(Int(lockTTL))s")
            onEvent?(.expire, lock.agent, lock.path, L("not released in %@ s", String(Int(lockTTL))))
            handOff(path: lock.path)
        }
        detector.prune(now: now)
        abandonedTickets = abandonedTickets.filter { now.timeIntervalSince($0.value) < 600 }
    }

    // MARK: Internals

    private func grant(path: String, agent: String, session: String?) {
        let now = Date()
        locks[path] = FileLock(path: path, agent: agent, session: session, acquiredAt: now, expiresAt: now.addingTimeInterval(lockTTL))
        locksGranted += 1
        Log.info("GRANT \(agent) \(path)")
        onEvent?(.grant, agent, path, nil)
    }

    private func handOff(path: String) {
        guard var list = waiters[path], !list.isEmpty else { return }
        let next = list.removeFirst()
        waiters[path] = list.isEmpty ? nil : list
        grant(path: path, agent: next.request.agent, session: next.request.session)
        next.continuation.resume(returning: .granted(waited: Date().timeIntervalSince(next.request.since), reentrant: false))
    }

    private func timeOutWaiter(ticket: UUID, path: String) {
        guard let idx = waiters[path]?.firstIndex(where: { $0.request.id == ticket }),
              let waiter = waiters[path]?.remove(at: idx) else { return }
        if waiters[path]?.isEmpty == true { waiters[path] = nil }
        Log.info("TIMEOUT \(waiter.request.agent) gave up waiting for \(path)")
        onEvent?(.timeout, waiter.request.agent, path, nil)
        waiter.continuation.resume(returning: .timeout(holder: locks[path]?.agent ?? "unknown"))
    }

    /// Called once a lock is granted, with the hash of the content the agent is about to change.
    /// Returns the verdict if this grant tripped the airbag; the caller then gives the lock back.
    func recordGrantedState(path: String, hash: String, agent: String) -> LoopDetector.Verdict? {
        guard let verdict = detector.noteState(path: path, hash: hash, agent: agent) else { return nil }
        trip(path: path, verdict: verdict)
        return verdict
    }

    private func trip(path: String, verdict: LoopDetector.Verdict) {
        guard !isTripped else { return }
        isTripped = true
        trippedFile = path
        trippedAt = Date()
        tripKind = verdict.kind
        tripVerdict = verdict
        tripReason = verdict.reason
        Log.info("TRIPPED \(verdict.reason)")
        onEvent?(.trip, "airbag", path, verdict.localized)
        // Everyone still queued is told to stop as well.
        let pending = waiters.values.flatMap { $0 }
        waiters.removeAll()
        for waiter in pending {
            waiter.continuation.resume(returning: .tripped(reason: tripReason!))
        }
        onTrip?(path, verdict.localized)
    }
}
