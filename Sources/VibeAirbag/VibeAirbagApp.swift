import AppKit
import SwiftUI

@main
@MainActor
enum Entry {
    static var model: AppModel?
    private static var signalSources: [any DispatchSourceSignal] = []

    static func main() {
        let options = LaunchOptions.parse(CommandLine.arguments, env: ProcessInfo.processInfo.environment)
        if let i = CommandLine.arguments.firstIndex(of: "--render-ui") {
            let args = CommandLine.arguments
            exit(UIRender.runPNGs(outputDir: i + 1 < args.count ? args[i + 1] : "ui-renders"))
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-demo") {
            let args = CommandLine.arguments
            exit(UIRender.runDemoGIF(output: i + 1 < args.count ? args[i + 1] : "demo.gif"))
        }
        if let i = CommandLine.arguments.firstIndex(of: "--integrate") {
            exit(runIntegrationCLI(Array(CommandLine.arguments.dropFirst(i + 1)), options: options))
        }
        let model = AppModel(options: options)
        Entry.model = model
        model.start()
        if CommandLine.arguments.contains("--demo-animate") {
            // Demo agents from the first frame, before the process scanner shows real ones.
            UIRender.makeDemoProject(model, root: URL(fileURLWithPath: "/tmp/vibeairbag-live-demo"))
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                await UIRender.animatedDemo(model)
            }
        } else if CommandLine.arguments.contains("--demo") {
            UIRender.makeDemoProject(model, root: URL(fileURLWithPath: "/tmp/vibeairbag-live-demo"))
            // Scripted agents and events for screenshots; use with --data-dir and --preferred-port.
            Task { @MainActor in await UIRender.liveDemo(model) }
        }

        if options.headless {
            Log.info("headless mode (no UI); data dir \(options.dataDir.path)")
            signal(SIGPIPE, SIG_IGN)
            // Clean up the port file on Ctrl-C / kill.
            for sig in [SIGINT, SIGTERM] {
                signal(sig, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
                source.setEventHandler {
                    MainActor.assumeIsolated { Entry.model?.shutdown() }
                    exit(0)
                }
                source.resume()
                signalSources.append(source)
            }
            dispatchMain()
        } else {
            VibeAirbagApp.main()
        }
    }
}

/// `VibeAirbag --integrate <tool> on|off|status`: the Setup tab's toggles, scriptable.
@MainActor
func runIntegrationCLI(_ args: [String], options: LaunchOptions) -> Int32 {
    let ids = IntegrationTarget.allCases.map(\.rawValue).joined(separator: "|")
    guard let id = args.first, let target = IntegrationTarget(rawValue: id) else {
        print("usage: VibeAirbag --integrate <\(ids)> on|off|status")
        return 64
    }
    let integrator = Integrator(scripts: ScriptInstaller.install(into: options.binDir), backupsDir: options.backupsDir)
    switch args.dropFirst().first ?? "status" {
    case "on": integrator.setEnabled(target, true)
    case "off": integrator.setEnabled(target, false)
    default: break
    }
    let s = integrator.status(target)
    print("\(target.name): \(s.enabled ? "enabled" : "disabled") (\(s.installed ? "detected" : "not detected")) \(s.configPath)")
    if let backup = integrator.lastBackup { print("backup: \(backup)") }
    if let error = s.error { print("error: \(error)"); return 1 }
    return 0
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // LSUIElement covers the bundled app; this covers `swift run`.
        NSApp.setActivationPolicy(.accessory)
    }

    /// Clicking the app in the Dock or Finder while it runs brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NotificationCenter.default.post(name: .openMainWindow, object: nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Entry.model?.shutdown() }
    }
}

struct VibeAirbagApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = Entry.model!

    /// `--pane agents|locks|activity|rewind|integrations` picks the first pane shown.
    static var launchPane: SidebarItem {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--pane"), i + 1 < args.count else { return .overview }
        return SidebarItem(rawValue: args[i + 1]) ?? .overview
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environment(model)
        } label: {
            StatusBarLabel(model: model)
                .modifier(OpenDashboardAtLaunch())
        }
        .menuBarExtraStyle(.window)

        // The full app: a resizable window with a sidebar. Opens at launch (unless --background)
        // and from the popover, the Dock or Finder.
        Window("VibeAirbag", id: "main") {
            MainWindowView(initial: Self.launchPane)
                .environment(model)
        }
        .defaultSize(width: 1080, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Airbag") {
                Button("Reset Airbag") { model.resetAirbag() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(!model.engine.isTripped)
                Button("Copy Safety Prompt") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Airbag.safetyPrompt, forType: .string)
                }
                Divider()
                Button("Open Snapshots Folder") { NSWorkspace.shared.open(model.snapshots.directory) }
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

extension Notification.Name {
    static let openMainWindow = Notification.Name("VibeAirbagOpenMainWindow")
}

/// Opens the main window at launch (skipped with --background, e.g. for a login item) and on
/// reopen. The menu bar label is the one view that always exists, so it carries openWindow.
private struct OpenDashboardAtLaunch: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var done = false

    func body(content: Content) -> some View {
        content
            .task {
                guard !done else { return }
                done = true
                if !CommandLine.arguments.contains("--background") { open() }
                if CommandLine.arguments.contains("--settings") {   // also used for screenshots
                    try? await Task.sleep(for: .milliseconds(600))
                    openSettings()
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openMainWindow)) { _ in open() }
    }

    private func open() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
