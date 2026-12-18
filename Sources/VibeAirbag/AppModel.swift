import AppKit
import Foundation
import Observation

/// Wires the engine, HTTP server, snapshots, process monitor and keep-awake together.
@MainActor
@Observable
final class AppModel {
    let options: LaunchOptions
    let engine: AirbagEngine
    let snapshots: SnapshotStore
    let monitor: ProcessMonitor
    let keepAwake: KeepAwake
    let integrator: Integrator
    let scripts: ScriptInstaller.Installed
    let activity = ActivityLog()
    @ObservationIgnored let notifier: Notifier

    private(set) var serverState: ServerState = .starting
    var boundPort: UInt16? {
        if case .listening(let port) = serverState { return port }
        return nil
    }

    var autoKeepAwake: Bool {
        didSet {
            UserDefaults.standard.set(autoKeepAwake, forKey: "autoKeepAwake")
            updateKeepAwake()
        }
    }

    @ObservationIgnored private var server: HTTPServer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    init(options: LaunchOptions) {
        self.options = options
        engine = AirbagEngine(lockTTL: options.lockTTL)
        snapshots = SnapshotStore(directory: options.snapshotsDir)
        monitor = ProcessMonitor()
        keepAwake = KeepAwake()
        notifier = Notifier(enabled: options.notificationsEnabled)
        scripts = ScriptInstaller.install(into: options.binDir)
        integrator = Integrator(scripts: scripts, backupsDir: options.backupsDir)
        autoKeepAwake = UserDefaults.standard.object(forKey: "autoKeepAwake") as? Bool ?? true
        if let error = scripts.error { Log.info("SCRIPTS \(error)") }
    }

    func start() {
        engine.onTrip = { [weak self] _, reason in
            self?.notifier.post(title: L("Airbag Deployed"), body: L("%@. Review it, then press Reset Airbag.", reason))
        }
        engine.onEvent = { [weak self] kind, agent, path, detail in
            self?.activity.add(kind, agent: agent, file: path, detail: detail)
        }
        monitor.onChange = { [weak self] _ in self?.updateKeepAwake() }
        monitor.start()

        let server = HTTPServer(
            ports: options.candidatePorts,
            onState: { [weak self] state in
                Task { @MainActor in self?.serverStateChanged(state) }
            },
            handler: { [weak self] request, context in
                guard let self else { return HTTPResponse.json(503, ["status": "SHUTTING_DOWN"]) }
                return await self.handle(request, context)
            })
        self.server = server
        server.start()

        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.engine.sweepExpired()
            }
        }
    }

    var activeAgentCount: Int { monitor.agents.count }

    private func serverStateChanged(_ state: ServerState) {
        serverState = state
        switch state {
        case .listening(let port):
            Log.info("LISTENING http://127.0.0.1:\(port)")
            // Scripts discover the port here, so integrations survive a port change.
            try? Data("\(port)\n".utf8).write(to: options.portFile, options: .atomic)
        case .failed(let msg):
            Log.info("SERVER-ERROR \(msg)")
        case .starting:
            break
        }
    }

    /// Removes the port file on quit so scripts fail open instead of calling a dead port.
    func shutdown() {
        if let port = boundPort,
           let text = try? String(contentsOf: options.portFile, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines) == String(port) {
            try? FileManager.default.removeItem(at: options.portFile)
        }
        keepAwake.set(false, reason: "")
    }

    private func updateKeepAwake() {
        let count = monitor.agents.count
        keepAwake.set(autoKeepAwake && count > 0, reason: "VibeAirbag: \(count) AI agent(s) running")
    }

    // MARK: UI actions

    func resetAirbag() { engine.reset() }

    func rewind(_ record: SnapshotRecord) async -> Bool {
        do {
            try await snapshots.rewind(record)
            activity.add(.rewind, agent: L("you"), file: record.originalPath, detail: L("to the version before %@", record.agent))
            return true
        } catch {
            notifier.post(title: L("Rewind failed"), body: error.localizedDescription)
            return false
        }
    }

    // MARK: HTTP API

    func handle(_ req: HTTPRequest, _ ctx: ConnectionContext) async -> HTTPResponse {
        // Browsers always send Origin on cross-site requests; agents never do. Blocks drive-by
        // web pages from resetting the airbag or grabbing locks.
        if req.headers["origin"] != nil {
            return .json(403, ["status": "FORBIDDEN", "message": "Browser requests are not accepted"])
        }
        guard req.method == "GET" || req.method == "POST" else {
            return .json(405, ["status": "METHOD_NOT_ALLOWED"])
        }

        switch req.path {
        case "/health":
            return .json(200, ["status": "OK", "app": "VibeAirbag", "version": Airbag.version, "pid": Int(getpid())])
        case "/acquire":
            return await handleAcquire(req, ctx)
        case "/release":
            guard let raw = req.query["file"], let path = canonicalPath(raw) else {
                return .json(400, ["status": "BAD_REQUEST", "message": "file must be an absolute path"])
            }
            let session = req.query["session"].flatMap { $0.isEmpty ? nil : $0 }
            switch engine.release(path: path, agent: req.query["agent"], session: session) {
            case .released: return .json(200, ["status": "RELEASED", "file": path])
            case .notLocked: return .json(200, ["status": "NOT_LOCKED", "file": path])
            case .notOwner(let holder): return .json(409, ["status": "NOT_OWNER", "file": path, "holder": holder])
            }
        case "/reset":
            engine.reset()
            return .json(200, ["status": "ARMED"])
        case "/status":
            return .json(200, statusJSON())
        default:
            return .json(404, ["status": "NOT_FOUND", "endpoints": ["/acquire", "/release", "/reset", "/status", "/health"]])
        }
    }

    private func handleAcquire(_ req: HTTPRequest, _ ctx: ConnectionContext) async -> HTTPResponse {
        guard let raw = req.query["file"], let path = canonicalPath(raw) else {
            return .json(400, ["status": "BAD_REQUEST", "message": "file must be an absolute path"])
        }
        let agent = (req.query["agent"]?.isEmpty == false ? req.query["agent"]! : "unknown-agent")
        let session = req.query["session"].flatMap { $0.isEmpty ? nil : $0 }
        let wait = min(max(Double(req.query["timeout"] ?? "") ?? Airbag.defaultWait, 0), Airbag.maxWait)
        let ticket = UUID()
        ctx.onClientGone { [weak self] in
            Task { @MainActor in self?.engine.cancel(ticket: ticket) }
        }

        let outcome = await engine.acquire(agent: agent, session: session, path: path, timeout: wait, ticket: ticket)
        switch outcome {
        case .granted(let waited, let reentrant):
            let hash = await Task.detached(priority: .userInitiated) { ContentHasher.hash(path: path) }.value
            if let verdict = engine.recordGrantedState(path: path, hash: hash, agent: agent) {
                engine.release(path: path, agent: agent)
                return .json(423, ["status": "TRIPPED", "file": path, "kind": "\(verdict.kind)",
                                   "message": "Airbag Deployed: \(verdict.reason). Stop editing and ask the user to review; they must press Reset Airbag."])
            }
            let snapshot = await snapshots.capture(path: path, agent: agent)
            if let snapshot { activity.add(.snapshot, agent: agent, file: path, detail: snapshot.isClone ? L("APFS clone") : L("copy")) }
            var body: [String: Any] = [
                "status": "GRANTED", "file": path, "agent": agent,
                "waited_ms": Int(waited * 1000), "reentrant": reentrant,
                "expires_in": Int(options.lockTTL),
            ]
            if let snapshot {
                body["snapshot"] = snapshot.snapshotPath
                body["snapshot_clone"] = snapshot.isClone
            }
            return .json(200, body)
        case .tripped(let reason):
            return .json(423, ["status": "TRIPPED", "file": path,
                               "message": "Airbag Deployed: \(reason). Stop editing and ask the user to review; they must press Reset Airbag."])
        case .timeout(let holder):
            return .json(408, ["status": "TIMEOUT", "file": path, "holder": holder,
                               "message": "\(holder) still holds the lock after \(Int(wait))s"])
        case .cancelled:
            return .json(499, ["status": "CANCELLED", "file": path])
        }
    }

    private func statusJSON() -> [String: Any] {
        let iso = ISO8601DateFormatter()
        var body: [String: Any] = [
            "status": engine.isTripped ? "TRIPPED" : (engine.isQueuing ? "QUEUING" : "ARMED"),
            "tripped": engine.isTripped,
            "conflicts_blocked": engine.conflictsBlocked,
            "locks_granted": engine.locksGranted,
            "locks_expired": engine.locksExpired,
            "keep_awake": keepAwake.isActive,
            "locks": engine.sortedLocks.map {
                ["file": $0.path, "agent": $0.agent, "acquired_at": iso.string(from: $0.acquiredAt),
                 "expires_in": max(0, Int($0.expiresAt.timeIntervalSinceNow.rounded(.up)))] as [String: Any]
            },
            "queue": engine.queue.map {
                ["file": $0.path, "agent": $0.agent, "waiting_ms": Int(-$0.since.timeIntervalSinceNow * 1000)] as [String: Any]
            },
            "snapshots": snapshots.recent.map {
                ["file": $0.originalPath, "agent": $0.agent, "snapshot": $0.snapshotPath,
                 "clone": $0.isClone, "at": iso.string(from: $0.date)] as [String: Any]
            },
            "agents": monitor.agents.map {
                ["pid": Int($0.pid), "kind": $0.kind.rawValue, "paused": $0.isStopped, "cwd": $0.cwd ?? ""] as [String: Any]
            },
        ]
        if let reason = engine.tripReason { body["trip_reason"] = reason }
        if let kind = engine.tripKind { body["trip_kind"] = "\(kind)" }
        return body
    }
}
