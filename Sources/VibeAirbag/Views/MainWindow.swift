import AppKit
import SwiftUI

/// The full app window: a sidebar of sections, native tables and forms, a status toolbar.
enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case overview, agents, locks, activity, rewind, integrations

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: L("Overview")
        case .agents: L("Agents")
        case .locks: L("File Locks")
        case .activity: L("Activity")
        case .rewind: L("Rewind")
        case .integrations: L("Integrations")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .agents: "cpu"
        case .locks: "lock"
        case .activity: "list.bullet.rectangle"
        case .rewind: "clock.arrow.circlepath"
        case .integrations: "puzzlepiece.extension"
        }
    }
}

struct MainWindowView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SidebarItem?

    init(initial: SidebarItem = .overview) {
        _selection = State(initialValue: initial)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    row(.overview)
                    row(.agents, badge: model.monitor.agents.count)
                    row(.locks, badge: model.engine.locks.count + model.engine.queue.count)
                    row(.activity)
                    row(.rewind, badge: model.snapshots.records.count)
                }
                Section("Setup") {
                    row(.integrations)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
        } detail: {
            Group {
                switch selection ?? .overview {
                case .overview: OverviewPane(select: { selection = $0 })
                case .agents: AgentsPane()
                case .locks: LocksPane()
                case .activity: ActivityPane()
                case .rewind: RewindPane()
                case .integrations: IntegrationsPane()
                }
            }
            .frame(minWidth: 560, minHeight: 440)
        }
        .navigationTitle((selection ?? .overview).title)
        .onReceive(NotificationCenter.default.publisher(for: .showPane)) { note in
            if let item = note.object as? SidebarItem { withAnimation { selection = item } }
        }
        .toolbar { MainToolbar() }
        .onAppear { AppPresence.windowOpened() }
        .onDisappear { AppPresence.windowClosed() }
    }

    private func row(_ item: SidebarItem, badge: Int = 0) -> some View {
        Label(item.title, systemImage: item.symbol)
            .badge(badge)
            .tag(item)
    }
}

/// The app shows in the Dock and ⌘-Tab only while its window is open; otherwise it is a menu bar app.
@MainActor
enum AppPresence {
    private static var openWindows = 0

    static func windowOpened() {
        openWindows += 1
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func windowClosed() {
        openWindows = max(0, openWindows - 1)
        if openWindows == 0 { NSApp.setActivationPolicy(.accessory) }
    }
}

// MARK: - Toolbar

private struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .status) {
            StatusCapsule()
        }
        ToolbarItemGroup(placement: .primaryAction) {
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings: language, keep-awake, lock server")
            if model.engine.isTripped {
                Button {
                    model.resetAirbag()
                } label: {
                    Label("Reset Airbag", systemImage: "arrow.counterclockwise")
                }
                .help("Re-arm the airbag and let agents edit again")
            }
        }
    }
}

struct StatusCapsule: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let phase = model.phase
        HStack(spacing: 6) {
            Image(systemName: phase.symbol)
                .foregroundStyle(phase == .idle ? Color.green : phase.color)
            Text(phase.title)
                .font(.callout.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background((phase == .idle ? Color.green : phase.color).opacity(0.12), in: Capsule())
        .help(model.engine.tripReasonLocalized ?? phase.title)
    }
}

extension AirbagPhase {
    var title: String {
        switch self {
        case .idle, .armed: L("Armed")
        case .queuing: L("Queuing Conflict")
        case .tripped: L("Airbag Deployed")
        }
    }
}

private struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 6) {
                ServerDot(state: model.serverState)
                    .frame(width: 16)
                Text(serverText)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Image(systemName: model.keepAwake.isActive ? "cup.and.saucer.fill" : "moon.zzz")
                    .font(.caption)
                    .foregroundStyle(model.keepAwake.isActive ? .green : .secondary)
                    .frame(width: 16)
                Text(model.keepAwake.isActive ? L("Keeping Mac awake") : L("Sleep allowed"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var serverText: String {
        switch model.serverState {
        case .starting: L("starting…")
        case .listening(let port): "127.0.0.1:\(String(port))"
        case .failed: L("server offline")
        }
    }
}

// MARK: - Overview

private struct OverviewPane: View {
    @Environment(AppModel.self) private var model
    let select: (SidebarItem) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StatusHero()

                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        MetricTile(value: model.monitor.agents.count, label: "Agents running", symbol: "cpu", tint: .accentColor) { select(.agents) }
                        MetricTile(value: model.engine.locks.count, label: "Files locked", symbol: "lock.fill", tint: .blue) { select(.locks) }
                        MetricTile(value: model.engine.conflictsBlocked, label: "Conflicts blocked", symbol: "hand.raised.fill", tint: .orange) { select(.locks) }
                        MetricTile(value: model.snapshots.records.count, label: "Snapshots", symbol: "clock.arrow.circlepath", tint: .purple) { select(.rewind) }
                    }
                }

                HStack(alignment: .top, spacing: 16) {
                    GroupBox {
                        if model.monitor.agents.isEmpty {
                            PaneEmpty(symbol: "cpu", text: "No AI agents running")
                        } else {
                            VStack(spacing: 0) {
                                ForEach(model.monitor.agents) { agent in
                                    AgentLine(agent: agent)
                                    if agent.id != model.monitor.agents.last?.id { Divider() }
                                }
                            }
                        }
                    } label: {
                        PaneLabel(title: "Agents", action: "Show All") { select(.agents) }
                    }
                    .frame(maxWidth: .infinity)

                    GroupBox {
                        if model.activity.events.isEmpty {
                            PaneEmpty(symbol: "list.bullet.rectangle", text: "Nothing yet")
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(model.activity.events.prefix(8)) { ActivityLine(event: $0) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                        }
                    } label: {
                        PaneLabel(title: "Recent Activity", action: "Show All") { select(.activity) }
                    }
                    .frame(maxWidth: .infinity)
                }

                GroupBox {
                    ProtectedTools()
                } label: {
                    PaneLabel(title: "Protected Tools", action: "Manage") { select(.integrations) }
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
        }
    }
}

private struct StatusHero: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let phase = model.phase
        let tint = phase == .idle ? Color.green : phase.color
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: phase.symbol)
                .font(.system(size: 38, weight: .regular))
                .foregroundStyle(tint)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(phase.title).font(.title2.weight(.semibold))
                Text(subtitle)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if phase == .tripped {
                Button("Reset Airbag") { model.resetAirbag() }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
            }
        }
        .padding(18)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.25)))
    }

    private var subtitle: String {
        let engine = model.engine
        switch model.phase {
        case .tripped:
            return L("%@. Every edit is blocked until you reset.", engine.tripReasonLocalized ?? L("Edit loop detected"))
        case .queuing:
            if let first = engine.queue.first {
                let holder = engine.locks[first.path]?.agent ?? L("another agent")
                return L("%@ is waiting for %@ to finish %@.", first.agent, holder, (first.path as NSString).lastPathComponent)
            }
            return L("An agent is waiting for a file.")
        case .idle, .armed:
            return L("File locks, APFS snapshots and the loop breaker are on. Agents take turns on each file.")
        }
    }
}

private struct MetricTile: View {
    let value: Int
    let label: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(tint)
                Text("\(value)")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(L(label))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct PaneLabel: View {
    let title: String
    let action: String
    let perform: () -> Void

    var body: some View {
        HStack {
            Text(L(title)).font(.headline)
            Spacer()
            Button(L(action), action: perform)
                .buttonStyle(.link)
                .font(.callout)
        }
    }
}

struct PaneEmpty: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tertiary)
            Text(L(text)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 90)
    }
}

private struct AgentLine: View {
    let agent: AgentProcess

    var body: some View {
        HStack(spacing: 10) {
            LogoView(key: agent.kind.logoKey, fallback: agent.kind.symbol, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(agent.kind.rawValue).font(.body.weight(.medium))
                Text([agent.cwd.map { ($0 as NSString).lastPathComponent }, agent.gitBranch].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(agent.isStopped ? L("Paused") : L("Running"))
                .font(.caption)
                .foregroundStyle(agent.isStopped ? .orange : .secondary)
        }
        .padding(.vertical, 7)
    }
}

private struct ActivityLine: View {
    let event: ActivityEvent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(logTime(event.at))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Text(event.kind.rawValue)
                .fontWeight(.semibold)
                .foregroundStyle(ActivityFeed.color(event.kind))
                .frame(width: 58, alignment: .leading)
            Text(event.kind == .trip ? (event.detail ?? "") : event.kind == .reset ? "\(event.agent)  \(event.file)" : "\(event.agent)  \((event.file as NSString).lastPathComponent)")
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(.caption, design: .monospaced))
    }
}

/// Logos of the integrations that are switched on, split by how strongly they are enforced.
private struct ProtectedTools: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let on = IntegrationTarget.allCases.filter { model.integrator.status($0).enabled }
        if on.isEmpty {
            HStack {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text("No agent is connected yet. Switch on the tools you use in Integrations.")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 6)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                row(L("Enforced"), on.filter(\.isEnforced), tint: .green, symbol: "lock.shield")
                row(L("Advisory"), on.filter { !$0.isEnforced }, tint: .secondary, symbol: "hand.raised")
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ targets: [IntegrationTarget], tint: Color, symbol: String) -> some View {
        if !targets.isEmpty {
            HStack(spacing: 14) {
                Label(L(title), systemImage: symbol)
                    .foregroundStyle(tint)
                    .frame(width: 100, alignment: .leading)
                ForEach(targets) { t in
                    HStack(spacing: 6) {
                        LogoView(key: t.logoKey, size: 18)
                        Text(t.name)
                    }
                }
                Spacer()
            }
        }
    }
}

// MARK: - Agents

private struct AgentsPane: View {
    @Environment(AppModel.self) private var model
    @State private var selection: AgentProcess.ID?
    @State private var killTarget: AgentProcess?

    var body: some View {
        Group {
            if model.monitor.agents.isEmpty {
                PaneEmpty(symbol: "cpu", text: "No AI agents running. Start Claude Code, Qwen Code, Codex, Gemini CLI…")
                    .frame(maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Table(model.monitor.agents, selection: $selection) {
                        TableColumn("Agent") { agent in
                            HStack(spacing: 8) {
                                LogoView(key: agent.kind.logoKey, fallback: agent.kind.symbol, size: 18)
                                Text(agent.kind.rawValue)
                            }
                        }
                        .width(min: 140, ideal: 170)
                        TableColumn("Project") { agent in
                            Text(agent.cwd.map(displayPath) ?? "—")
                                .lineLimit(1).truncationMode(.head)
                                .help(agent.cwd ?? "")
                        }
                        .width(min: 140, ideal: 240)
                        TableColumn("Branch") { agent in
                            Text(agent.gitBranch ?? "—").font(.system(.body, design: .monospaced))
                        }
                        .width(min: 80, ideal: 130)
                        TableColumn("PID") { agent in
                            Text(String(agent.pid)).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        .width(60)
                        TableColumn("Uptime") { agent in
                            Text(agent.startedAt.map { AgentRow.uptime(from: $0, to: context.date) } ?? "—")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        .width(70)
                        TableColumn("State") { agent in
                            Text(agent.isStopped ? L("Paused") : L("Running"))
                                .foregroundStyle(agent.isStopped ? .orange : .green)
                        }
                        .width(70)
                        TableColumn("") { agent in
                            HStack(spacing: 4) {
                                Button {
                                    act(agent.isStopped ? .resume : .pause, agent)
                                } label: {
                                    Image(systemName: agent.isStopped ? "play.fill" : "pause.fill")
                                }
                                .help(agent.isStopped ? L("Resume (SIGCONT)") : L("Pause with all child processes (SIGSTOP)"))
                                Button {
                                    killTarget = agent
                                } label: {
                                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                                }
                                .help("Kill with all child processes (SIGKILL)")
                            }
                            .buttonStyle(.borderless)
                        }
                        .width(56)
                    }
                    .quietTable()
                    .contextMenu(forSelectionType: AgentProcess.ID.self) { ids in
                        if let agent = model.monitor.agents.first(where: { ids.contains($0.id) }) {
                            Button(agent.isStopped ? L("Resume") : L("Pause")) { act(agent.isStopped ? .resume : .pause, agent) }
                            if let cwd = agent.cwd {
                                Button("Show Project in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: cwd)) }
                            }
                            Divider()
                            Button("Kill…", role: .destructive) { killTarget = agent }
                        }
                    }
                }
            }
        }
        .confirmationDialog(L("Kill %@?", killTarget?.kind.rawValue ?? L("agent")), isPresented: Binding(
            get: { killTarget != nil }, set: { if !$0 { killTarget = nil } })) {
            Button("Kill", role: .destructive) {
                if let target = killTarget { act(.kill, target) }
                killTarget = nil
            }
        } message: {
            Text(L("PID %@ and all its child processes get SIGKILL. Unsaved work in that session is lost.", killTarget.map { String($0.pid) } ?? ""))
        }
    }

    private func act(_ action: PanicAction, _ agent: AgentProcess) {
        Task { await model.monitor.perform(action, on: agent) }
    }
}

// MARK: - Locks

private struct LocksPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VSplitView {
                VStack(alignment: .leading, spacing: 0) {
                    PaneHeader(title: "Held", count: model.engine.locks.count,
                               note: L("Locks release themselves after %@ s.", String(Int(model.engine.lockTTL))))
                    Table(model.engine.sortedLocks) {
                        TableColumn("File") { lock in
                            Label((lock.path as NSString).lastPathComponent, systemImage: "lock.fill")
                                .help(lock.path)
                        }
                        .width(min: 160, ideal: 220)
                        TableColumn("Folder") { lock in
                            Text(displayPath((lock.path as NSString).deletingLastPathComponent))
                                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        }
                        TableColumn("Held by") { lock in AgentBadge(agent: lock.agent, tint: .blue) }
                            .width(min: 140, ideal: 180)
                        TableColumn("Auto-release") { lock in
                            Text("\(max(0, Int(lock.expiresAt.timeIntervalSince(context.date).rounded(.up)))) s")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        .width(90)
                    }
                    .quietTable()
                    .overlay { if model.engine.locks.isEmpty { PaneEmpty(symbol: "lock.open", text: "No files locked") } }
                }
                .frame(minHeight: 160)

                VStack(alignment: .leading, spacing: 0) {
                    PaneHeader(title: "Waiting", count: model.engine.queue.count,
                               note: model.engine.conflictsBlocked == 1 ? L("1 conflict blocked since launch.") : L("%@ conflicts blocked since launch.", String(model.engine.conflictsBlocked)))
                    Table(model.engine.queue) {
                        TableColumn("Agent") { q in AgentBadge(agent: q.agent, tint: .orange) }
                            .width(min: 140, ideal: 180)
                        TableColumn("Waiting for") { q in Text((q.path as NSString).lastPathComponent).help(q.path) }
                        TableColumn("Holder") { q in Text(model.engine.locks[q.path]?.agent ?? "—").foregroundStyle(.secondary) }
                        TableColumn("Waited") { q in
                            Text("\(Int(context.date.timeIntervalSince(q.since))) s").monospacedDigit().foregroundStyle(.orange)
                        }
                        .width(70)
                    }
                    .quietTable()
                    .overlay { if model.engine.queue.isEmpty { PaneEmpty(symbol: "hourglass", text: "No agent is waiting") } }
                }
                .frame(minHeight: 140)
            }
        }
    }
}

private struct PaneHeader: View {
    let title: String
    let count: Int
    let note: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(L(title)).font(.headline)
            Text("\(count)").font(.headline).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - Activity

private struct ActivityPane: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    private var rows: [ActivityEvent] {
        guard !query.isEmpty else { return model.activity.events }
        return model.activity.events.filter {
            "\($0.kind.rawValue) \($0.agent) \($0.file) \($0.detail ?? "")".localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        Table(rows) {
            TableColumn("Time") { e in
                Text(logTime(e.at)).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(80)
            TableColumn("Event") { e in
                Text(e.kind.rawValue)
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .foregroundStyle(ActivityFeed.color(e.kind))
            }
            .width(80)
            TableColumn("Agent") { e in
                HStack(spacing: 6) {
                    LogoView(key: logoKey(forAgentID: e.agent), fallback: e.kind == .trip ? "exclamationmark.shield.fill" : "person.crop.circle", size: 14)
                    Text(e.agent).font(.system(.body, design: .monospaced))
                }
            }
            .width(min: 140, ideal: 180)
            TableColumn("File") { e in
                Text(e.kind == .trip || e.kind == .reset ? "—" : (e.file as NSString).lastPathComponent).help(e.file)
            }
            .width(min: 120, ideal: 180)
            TableColumn("Detail") { e in
                Text(e.detail ?? "").foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    .help(e.detail ?? "")
            }
        }
        .quietTable()
        .searchable(text: $query, placement: .toolbar, prompt: "Filter events")
        .overlay { if model.activity.events.isEmpty { PaneEmpty(symbol: "list.bullet.rectangle", text: "No activity yet") } }
        .toolbar {
            ToolbarItem {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.activity.plainText, forType: .string)
                } label: {
                    Label("Copy Log", systemImage: "doc.on.doc")
                }
                .help("Copy the whole log as plain text")
                .disabled(model.activity.events.isEmpty)
            }
        }
    }
}

// MARK: - Rewind

private struct RewindPane: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SnapshotRecord.ID?
    @State private var confirm: SnapshotRecord?
    @State private var restored: SnapshotRecord.ID?

    var body: some View {
        Table(model.snapshots.records, selection: $selection) {
            TableColumn("File") { r in
                Label(r.fileName, systemImage: r.isClone ? "square.on.square.dashed" : "doc.on.doc")
                    .help(r.originalPath)
            }
            .width(min: 160, ideal: 220)
            TableColumn("Folder") { r in
                Text(displayPath((r.originalPath as NSString).deletingLastPathComponent))
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            TableColumn("Before edit by") { r in AgentBadge(agent: r.agent, tint: .purple) }
                .width(min: 130, ideal: 170)
            TableColumn("Taken") { r in
                Text(r.date, format: .relative(presentation: .named)).foregroundStyle(.secondary)
            }
            .width(110)
            TableColumn("") { r in
                Button(restored == r.id ? L("Restored") : L("Rewind")) { confirm = r }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(restored == r.id)
            }
            .width(80)
        }
        .quietTable()
        .contextMenu(forSelectionType: SnapshotRecord.ID.self) { ids in
            if let r = model.snapshots.records.first(where: { ids.contains($0.id) }) {
                Button(L("Rewind %@…", r.fileName)) { confirm = r }
                Button("Show Snapshot in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.snapshotPath)]) }
                Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.originalPath)]) }
            }
        }
        .overlay { if model.snapshots.records.isEmpty { PaneEmpty(symbol: "clock.arrow.circlepath", text: "No snapshots yet. One is taken each time an agent locks an existing file.") } }
        .toolbar {
            ToolbarItem {
                Button {
                    NSWorkspace.shared.open(model.snapshots.directory)
                } label: {
                    Label("Snapshots Folder", systemImage: "folder")
                }
                .help("Open the snapshots folder in Finder")
            }
        }
        .confirmationDialog(L("Rewind %@?", confirm?.fileName ?? ""), isPresented: Binding(
            get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Rewind") {
                guard let r = confirm else { return }
                confirm = nil
                Task {
                    if await model.rewind(r) {
                        restored = r.id
                        try? await Task.sleep(for: .seconds(2))
                        restored = nil
                    }
                }
            }
        } message: {
            Text(L("The file goes back to the version from before %@ edited it. The current version is snapshotted first, so this can be undone.", confirm?.agent ?? L("the agent")))
        }
    }
}

// MARK: - Integrations

private struct IntegrationsPane: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                ForEach(IntegrationTarget.allCases.filter(\.isEnforced)) { IntegrationFormRow(target: $0) }
            } header: {
                Text("Enforced")
            } footer: {
                Text("Hooks run before every edit. A busy file or a deployed airbag blocks the edit and tells the agent why.")
            }

            Section {
                ForEach(IntegrationTarget.allCases.filter { !$0.isEnforced }) { IntegrationFormRow(target: $0) }
            } header: {
                Text("Advisory (MCP)")
            } footer: {
                Text("These agents get acquire_file_lock and release_file_lock tools. They only help when the model calls them, so add the Safety Prompt to the agent's rules.")
            }

            Section("Safety Prompt") {
                Text(Airbag.safetyPrompt)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack {
                    Spacer()
                    Button(copied ? L("Copied") : L("Copy Safety Prompt")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Airbag.safetyPrompt, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    }
                }
            }

            if let backup = model.integrator.lastBackup {
                Section {
                    LabeledContent("Last backup") {
                        Button(displayPath(backup)) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: backup)])
                        }
                        .buttonStyle(.link)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.integrator.refresh() }
    }
}

private struct IntegrationFormRow: View {
    @Environment(AppModel.self) private var model
    let target: IntegrationTarget

    var body: some View {
        let status = model.integrator.status(target)
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { status.enabled }, set: { model.integrator.setEnabled(target, $0) })) {
                HStack(spacing: 10) {
                    LogoView(key: target.logoKey, size: 22)
                        .saturation(status.installed || status.enabled ? 1 : 0)
                        .opacity(status.installed || status.enabled ? 1 : 0.6)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(target.name)
                            if !status.installed {
                                Text("Not installed").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                        Text(displayPath(status.configPath))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .toggleStyle(.switch)
            .disabled(!status.installed && !status.enabled)
            if let error = status.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}

// MARK: - Settings (⌘,)

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("General") {
                Picker("Language", selection: Binding(
                    get: { AppLanguage.current },
                    set: { $0.applyAndRelaunch() })) {
                    ForEach(AppLanguage.allCases) { Text($0.label).tag($0) }
                }
                .help("VibeAirbag restarts to switch language")
                Toggle("Keep the Mac awake while AI agents are running", isOn: $model.autoKeepAwake)
                LabeledContent("Loop breaker") {
                    Text("Trips on 3 reverts in 5 min, 6 edits with no change, or more than 40 edits per minute on one file")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Lock auto-release", value: L("%@ seconds", String(Int(model.options.lockTTL))))
            }
            Section("Lock Server") {
                LabeledContent("Address") {
                    Text(model.boundPort.map { "127.0.0.1:\(String($0))" } ?? L("offline"))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
                LabeledContent("Hook script") {
                    Button(displayPath(model.scripts.hook.path)) {
                        NSWorkspace.shared.activateFileViewerSelecting([model.scripts.hook])
                    }
                    .buttonStyle(.link)
                }
                LabeledContent("MCP server") {
                    Button(displayPath(model.scripts.mcp.path)) {
                        NSWorkspace.shared.activateFileViewerSelecting([model.scripts.mcp])
                    }
                    .buttonStyle(.link)
                }
            }
            Section("Data") {
                LabeledContent("Snapshots") {
                    Button("Show in Finder") { NSWorkspace.shared.open(model.snapshots.directory) }
                }
                LabeledContent("Config backups") {
                    Button("Show in Finder") { NSWorkspace.shared.open(model.options.backupsDir) }
                }
            }
            Section {
                LabeledContent("Version", value: Airbag.version)
                LabeledContent("Source") {
                    Link("github.com/Lihaila/vibeairbag", destination: URL(string: "https://github.com/Lihaila/vibeairbag")!)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    /// Plain rows without alternating stripes: calmer with few rows.
    func quietTable() -> some View {
        self.alternatingRowBackgrounds(.disabled)
    }
}

extension Notification.Name {
    /// object: SidebarItem. Lets the scripted demo switch panes like a person would.
    static let showPane = Notification.Name("VibeAirbagShowPane")
}

/// Log timestamps stay HH:mm:ss in every language, like a terminal.
func logTime(_ date: Date) -> String {
    logTimeFormatter.string(from: date)
}

private let logTimeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm:ss"
    return f
}()
