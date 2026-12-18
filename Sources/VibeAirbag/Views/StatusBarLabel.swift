import AppKit
import SwiftUI

enum AirbagPhase {
    case idle, armed, queuing, tripped

    var symbol: String { self == .tripped ? "exclamationmark.shield.fill" : "shield.lefthalf.filled" }

    var color: Color {
        switch self {
        case .idle: .primary
        case .armed: .green
        case .queuing: .orange
        case .tripped: .red
        }
    }

    var nsColor: NSColor? {
        switch self {
        case .idle: nil
        case .armed: .systemGreen
        case .queuing: .systemOrange
        case .tripped: .systemRed
        }
    }
}

extension AppModel {
    var phase: AirbagPhase {
        if engine.isTripped { return .tripped }
        if engine.isQueuing { return .queuing }
        return monitor.agents.isEmpty && engine.locks.isEmpty ? .idle : .armed
    }
}

/// The menu bar item. MenuBarExtra renders SwiftUI images as templates (monochrome), so the
/// tinted states use a pre-coloured, non-template NSImage.
struct StatusBarLabel: View {
    let model: AppModel

    var body: some View {
        let phase = model.phase
        let count = model.activeAgentCount
        HStack(spacing: 3) {
            Image(nsImage: Self.icon(for: phase))
            if count > 0 { Text("\(count)").monospacedDigit() }
        }
        .accessibilityLabel("VibeAirbag, \(count) agents")
    }

    static func icon(for phase: AirbagPhase) -> NSImage {
        let base = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let tint = phase.nsColor else {
            let img = NSImage(systemSymbolName: phase.symbol, accessibilityDescription: "VibeAirbag")?
                .withSymbolConfiguration(base) ?? NSImage()
            img.isTemplate = true
            return img
        }
        let config = base.applying(.init(paletteColors: [tint]))
        let img = NSImage(systemSymbolName: phase.symbol, accessibilityDescription: "VibeAirbag")?
            .withSymbolConfiguration(config) ?? NSImage()
        img.isTemplate = false
        return img
    }
}
