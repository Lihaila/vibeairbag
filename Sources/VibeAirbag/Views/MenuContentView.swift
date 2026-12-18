import AppKit
import SwiftUI

enum PopoverTab: String, CaseIterable, Identifiable {
    case monitor = "Monitor", rewind = "Rewind", setup = "Setup"
    var id: String { rawValue }
}

struct MenuContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var tab: PopoverTab
    /// true in the resizable dashboard window, false in the menu bar popover.
    let inWindow: Bool

    init(initialTab: PopoverTab = .monitor, inWindow: Bool = false) {
        _tab = State(initialValue: initialTab)
        self.inWindow = inWindow
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("", selection: $tab) {
                ForEach(PopoverTab.allCases) { Text(L($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                Group {
                    switch tab {
                    case .monitor: MonitorTab(activityLimit: inWindow ? 60 : 12)
                    case .rewind: RewindTab()
                    case .setup: SetupTab()
                    }
                }
                .padding(inWindow ? 16 : 12)
            }
            .frame(minHeight: 300, maxHeight: inWindow ? .infinity : Self.maxScrollHeight)

            Divider()
            footer
        }
        .frame(minWidth: Self.width, maxWidth: inWindow ? .infinity : Self.width,
               minHeight: inWindow ? 520 : nil, maxHeight: inWindow ? .infinity : nil)
    }

    static let width: CGFloat = 440
    /// As tall as the screen allows (menu bar, header and footer subtracted), so nothing is cut off.
    static var maxScrollHeight: CGFloat {
        let visible = NSScreen.main?.visibleFrame.height ?? 900
        return max(360, visible - 150)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: model.phase.symbol)
                .font(.title3)
                .foregroundStyle(model.phase == .idle ? Color.accentColor : model.phase.color)
            VStack(alignment: .leading, spacing: 0) {
                Text("VibeAirbag").font(.headline)
                Text("Concurrency airbag for vibe coding").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PortChip()
            if !inWindow {
                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Image(systemName: "macwindow")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Open the VibeAirbag window")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text(L("v%@ · 100%% local · no telemetry", Airbag.version))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if case .failed(let msg) = model.serverState {
                Text(msg).font(.caption2).foregroundStyle(.red).lineLimit(1)
            }
            Spacer()
            Button("Open VibeAirbag") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            Text("·").foregroundStyle(.tertiary).font(.caption)
            SettingsLink { Text("Settings…") }
                .buttonStyle(.borderless)
                .font(.caption)
                .simultaneousGesture(TapGesture().onEnded { NSApp.activate(ignoringOtherApps: true) })
            Text("·").foregroundStyle(.tertiary).font(.caption)
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .font(.caption)
                .keyboardShortcut("q")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var serverText: String {
        switch model.serverState {
        case .starting: L("Starting server…")
        case .listening(let port): L("127.0.0.1:%@ · listening", String(port))
        case .failed(let msg): msg
        }
    }
}

struct ServerDot: View {
    let state: ServerState
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
    }
    private var color: Color {
        switch state {
        case .starting: .gray
        case .listening: .green
        case .failed: .red
        }
    }
}

/// Small rounded "pill" used for states and agent badges.
struct Pill: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(L(text))
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .foregroundStyle(tint)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String?
    var body: some View {
        HStack {
            Text(L(title).uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            if let trailing { Text(trailing).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(.top, 4)
    }
}

struct EmptyRow: View {
    let text: String
    var body: some View {
        Text(L(text))
            .font(.caption)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// `127.0.0.1:49153` in monospace; click to copy a ready-to-run status command.
struct PortChip: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        let port = model.boundPort ?? model.options.port
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("curl -s http://127.0.0.1:\(String(port))/status", forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            HStack(spacing: 4) {
                ServerDot(state: model.serverState)
                Text(copied ? L("curl copied") : "127.0.0.1:\(String(port))")
                    .font(.system(.caption, design: .monospaced))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.quaternary.opacity(0.6), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Copy: curl -s http://127.0.0.1:\(String(port))/status")
    }
}

/// An agent's official logo, or an SF Symbol fallback.
struct LogoView: View {
    let key: String?
    var fallback: String = "cpu"
    var size: CGFloat = 18

    var body: some View {
        if let key, let img = AgentLogo.image(key, size: size) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: fallback)
                .font(.system(size: size * 0.8))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

/// Agent id as a compact badge with its logo: [logo] qwen-code:5ad71d67
struct AgentBadge: View {
    let agent: String
    var tint: Color = .blue

    var body: some View {
        HStack(spacing: 4) {
            LogoView(key: logoKey(forAgentID: agent), fallback: "person.crop.circle", size: 12)
            Text(agent).font(.system(.caption2, design: .monospaced).weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(tint)
        .background(tint.opacity(0.12), in: Capsule())
    }
}
