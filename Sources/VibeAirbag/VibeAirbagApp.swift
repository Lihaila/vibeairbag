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

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Entry.model?.shutdown() }
    }
}

struct VibeAirbagApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = Entry.model!

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environment(model)
        } label: {
            StatusBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}
