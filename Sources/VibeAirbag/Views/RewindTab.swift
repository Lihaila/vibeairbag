import AppKit
import SwiftUI

struct RewindTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Recent APFS snapshots", trailing: "last 10")
            if let error = model.snapshots.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if model.snapshots.recent.isEmpty {
                EmptyRow(text: "No snapshots yet. One is taken automatically, using an APFS clone, each time an agent locks an existing file.")
            } else {
                ForEach(model.snapshots.recent) { SnapshotRow(record: $0) }
            }
            Button {
                NSWorkspace.shared.open(model.snapshots.directory)
            } label: {
                Label("Open Snapshots Folder", systemImage: "folder")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .padding(.top, 4)
        }
    }
}

struct SnapshotRow: View {
    @Environment(AppModel.self) private var model
    let record: SnapshotRecord
    @State private var state: RewindState = .idle

    enum RewindState { case idle, working, done, failed }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: record.isClone ? "square.on.square.dashed" : "doc.on.doc")
                .foregroundStyle(.purple).frame(width: 18)
                .help(record.isClone ? "APFS clone: uses no extra disk space until the file changes" : "Regular copy")
            VStack(alignment: .leading, spacing: 3) {
                Text(record.fileName).font(.system(.callout, design: .monospaced).weight(.medium)).lineLimit(1)
                HStack(spacing: 5) {
                    AgentBadge(agent: record.agent, tint: .purple)
                    Text(record.date, style: .relative).font(.caption2).foregroundStyle(.secondary)
                    + Text(" ago").font(.caption2).foregroundStyle(.secondary)
                }
                Text(displayPath((record.originalPath as NSString).deletingLastPathComponent))
                    .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 4)
            Button {
                state = .working
                Task {
                    state = await model.rewind(record) ? .done : .failed
                    try? await Task.sleep(for: .seconds(2))
                    state = .idle
                }
            } label: {
                switch state {
                case .idle: Text("Rewind")
                case .working: ProgressView().controlSize(.small)
                case .done: Label("Restored", systemImage: "checkmark").labelStyle(.titleAndIcon)
                case .failed: Text("Failed")
                }
            }
            .controlSize(.small)
            .disabled(state == .working)
            .help("Restore this version to \(displayPath(record.originalPath)). The current version is snapshotted first.")
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
