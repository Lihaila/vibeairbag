import AppKit
import SwiftUI

struct MonitorTab: View {
    @Environment(AppModel.self) private var model
    var activityLimit = 12

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            AirbagBanner()

            HStack(spacing: 8) {
                Stat(value: model.engine.conflictsBlocked, label: "conflicts blocked", tint: .orange)
                Stat(value: model.engine.locks.count, label: "locks held", tint: .blue)
                Stat(value: model.snapshots.records.count, label: "snapshots", tint: .purple)
            }

            HStack(spacing: 8) {
                Pill(text: model.keepAwake.isActive ? "Keep Awake: On" : "Keep Awake: Off",
                     systemImage: model.keepAwake.isActive ? "cup.and.saucer.fill" : "moon.zzz",
                     tint: model.keepAwake.isActive ? .green : .secondary)
                    .help("Prevents idle sleep while at least one AI agent is running")
                Spacer()
                Toggle("Auto keep-awake", isOn: $model.autoKeepAwake)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
            }

            SectionHeader(title: "Active agents", trailing: "\(model.monitor.agents.count)")
            if model.monitor.agents.isEmpty {
                EmptyRow(text: "No AI agents running. Start Claude Code, Qwen Code, Codex, Gemini CLI, OpenCode…")
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(spacing: 6) {
                        ForEach(model.monitor.agents) { AgentRow(agent: $0, now: context.date) }
                    }
                }
            }

            SectionHeader(title: "File locks", trailing: "\(model.engine.locks.count) held · \(model.engine.queue.count) waiting")
            if model.engine.locks.isEmpty && model.engine.queue.isEmpty {
                EmptyRow(text: "No files locked")
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(spacing: 6) {
                        ForEach(model.engine.sortedLocks) { LockRow(lock: $0, now: context.date) }
                        ForEach(model.engine.queue) { QueueRow(request: $0, now: context.date) }
                    }
                }
            }

            ActivityFeed(limit: activityLimit)
        }
    }
}

struct AirbagBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let phase = model.phase
        let tint = phase == .idle ? Color.green : phase.color
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: phase.symbol)
                    .font(.system(size: 24))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if phase == .tripped {
                Button {
                    model.resetAirbag()
                } label: {
                    Label("Reset Airbag", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.35)))
    }

    private var title: String {
        switch model.phase {
        case .idle, .armed: "Armed"
        case .queuing: "Queuing Conflict"
        case .tripped: "Airbag Deployed"
        }
    }

    private var subtitle: String {
        let engine = model.engine
        switch model.phase {
        case .tripped:
            return (engine.tripReason ?? "Loop detected") + ". All edits are blocked until you reset."
        case .queuing:
            if let first = engine.queue.first {
                let holder = engine.locks[first.path]?.agent ?? "another agent"
                return "\(first.agent) is waiting for \(holder) to finish \((first.path as NSString).lastPathComponent)"
            }
            return "An agent is waiting for a file lock"
        case .idle, .armed:
            return "File locks, APFS snapshots and the loop breaker are on. It trips when edits keep undoing each other."
        }
    }
}

struct Stat: View {
    let value: Int
    let label: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(value)")
                .font(.system(.title2, design: .monospaced).weight(.semibold))
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct AgentRow: View {
    @Environment(AppModel.self) private var model
    let agent: AgentProcess
    let now: Date
    @State private var confirmKill = false

    var body: some View {
        HStack(spacing: 10) {
            LogoView(key: agent.kind.logoKey, fallback: agent.kind.symbol, size: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(agent.kind.rawValue).font(.callout.weight(.semibold))
                    Pill(text: agent.isStopped ? "paused" : "running", tint: agent.isStopped ? .orange : .green)
                }
                HStack(spacing: 6) {
                    if let cwd = agent.cwd {
                        Label((cwd as NSString).lastPathComponent, systemImage: "folder")
                            .labelStyle(.titleAndIcon)
                            .help(displayPath(cwd))
                    }
                    if let branch = agent.gitBranch {
                        Label(branch, systemImage: "arrow.triangle.branch")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Text("pid \(String(agent.pid))" + (agent.startedAt.map { " · up \(Self.uptime(from: $0, to: now))" } ?? ""))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            if agent.isStopped {
                iconButton("play.fill", help: "Resume (SIGCONT)") { act(.resume) }
            } else {
                iconButton("pause.fill", help: "Pause (SIGSTOP), with all its child processes") { act(.pause) }
            }
            if confirmKill {
                Button("Kill?") { act(.kill); confirmKill = false }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
            } else {
                iconButton("xmark.octagon.fill", help: "Kill (SIGKILL). Click twice.", tint: .red) {
                    confirmKill = true
                    Task {
                        try? await Task.sleep(for: .seconds(3))
                        confirmKill = false
                    }
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    static func uptime(from start: Date, to now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86_400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return "\(s / 86_400)d \(s % 86_400 / 3600)h"
    }

    private func act(_ action: PanicAction) {
        Task { await model.monitor.perform(action, on: agent) }
    }

    private func iconButton(_ symbol: String, help: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18, height: 18)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

struct LockRow: View {
    let lock: AirbagEngine.FileLock
    let now: Date

    var body: some View {
        let remaining = max(0, lock.expiresAt.timeIntervalSince(now))
        let total = max(1, lock.expiresAt.timeIntervalSince(lock.acquiredAt))
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.blue).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text((lock.path as NSString).lastPathComponent)
                    .font(.system(.callout, design: .monospaced).weight(.medium))
                    .lineLimit(1)
                Text(displayPath((lock.path as NSString).deletingLastPathComponent))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                ProgressView(value: remaining, total: total)
                    .progressViewStyle(.linear)
                    .tint(.blue)
                    .controlSize(.mini)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                AgentBadge(agent: lock.agent, tint: .blue)
                Text("auto-release \(Int(remaining.rounded(.up)))s")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct QueueRow: View {
    let request: AirbagEngine.QueuedRequest
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hourglass").foregroundStyle(.orange).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                AgentBadge(agent: request.agent, tint: .orange)
                Text("waiting for \((request.path as NSString).lastPathComponent)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(Int(now.timeIntervalSince(request.since)))s")
                .font(.system(.callout, design: .monospaced).weight(.semibold))
                .foregroundStyle(.orange)
        }
        .padding(10)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.3)))
    }
}

/// Terminal-style live log, newest first.
struct ActivityFeed: View {
    @Environment(AppModel.self) private var model
    var limit = 12
    @State private var copied = false
    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("LIVE ACTIVITY").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.activity.plainText, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                .disabled(model.activity.events.isEmpty)
            }
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 3) {
                if model.activity.events.isEmpty {
                    Text("$ waiting for agents…")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.activity.events.prefix(limit)) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Self.time.string(from: event.at)).foregroundStyle(.tertiary)
                            Text(event.kind.rawValue)
                                .fontWeight(.bold)
                                .foregroundStyle(Self.color(event.kind))
                                .frame(width: 56, alignment: .leading)
                            Text(event.kind == .trip ? (event.detail ?? event.file) : event.agent)
                                .foregroundStyle(.primary)
                                .lineLimit(event.kind == .trip ? 3 : 1)
                            if event.kind != .trip && event.kind != .reset {
                                Text((event.file as NSString).lastPathComponent)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
        }
    }

    static func color(_ kind: ActivityEvent.Kind) -> Color {
        switch kind {
        case .grant: .green
        case .queue, .timeout, .expire: .orange
        case .release: .secondary
        case .trip: .red
        case .reset, .rewind: .blue
        case .snapshot: .purple
        }
    }
}
