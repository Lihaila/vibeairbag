import AppKit
import SwiftUI

struct SetupTab: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "One-click integrations")
            VStack(spacing: 6) {
                ForEach(IntegrationTarget.allCases) { IntegrationRow(target: $0) }
            }
            if let backup = model.integrator.lastBackup {
                Text(L("Backup saved: %@", displayPath(backup)))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }

            SectionHeader(title: "Local lock server")
            Card {
                HStack(spacing: 6) {
                    ServerDot(state: model.serverState)
                    Text("127.0.0.1:\(String(model.boundPort ?? model.options.port))").font(.callout.monospaced())
                    Spacer()
                    Text(serverLabel).font(.caption).foregroundStyle(.secondary)
                }
                if case .failed(let msg) = model.serverState {
                    Text(msg).font(.caption).foregroundStyle(.red)
                } else if let port = model.boundPort, port != LaunchOptions.defaultPort {
                    Text(L("49152 is taken by another process (often macOS's rapportd), so %@ is used. Hooks and the MCP server find it automatically.", String(port)))
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text(L("Hook: %@", displayPath(model.scripts.hook.path)))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let error = model.scripts.error {
                    Text(error).font(.caption2).foregroundStyle(.red)
                }
            }

            SectionHeader(title: "Other agents")
            Text("Paste this into any agent's rules (AGENTS.md, CLAUDE.md, GEMINI.md, .cursorrules) so it locks before every edit.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Airbag.safetyPrompt, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            } label: {
                Label(copied ? L("Copied!") : L("Copy Global Safety Prompt"),
                      systemImage: copied ? "checkmark" : "doc.on.clipboard")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .onAppear { model.integrator.refresh() }
    }

    private var serverLabel: String {
        switch model.serverState {
        case .starting: L("starting")
        case .listening: L("listening")
        case .failed: L("offline")
        }
    }
}

struct IntegrationRow: View {
    @Environment(AppModel.self) private var model
    let target: IntegrationTarget

    var body: some View {
        let status = model.integrator.status(target)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                LogoView(key: target.logoKey, size: 22)
                    .saturation(status.installed || status.enabled ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(target.name).font(.callout.weight(.medium))
                        if target.isEnforced {
                            Pill(text: "enforced", systemImage: "lock.shield", tint: .green)
                                .help("Hooks run before every edit; a busy file or a deployed airbag blocks the edit.")
                        } else {
                            Pill(text: "advisory", systemImage: "hand.raised", tint: .secondary)
                                .help("MCP tools: protection works when the model calls acquire_file_lock. Add the Safety Prompt to its rules.")
                        }
                        if !status.installed { Pill(text: "not detected") }
                    }
                    Text(displayPath(status.configPath))
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(
                    get: { status.enabled },
                    set: { model.integrator.setEnabled(target, $0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .disabled(!status.installed && !status.enabled)
            }
            if let error = status.error {
                Text(error).font(.caption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .opacity(status.installed || status.enabled ? 1 : 0.6)
    }
}
