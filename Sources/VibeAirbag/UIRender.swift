import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Developer tools that render the real popover offscreen with demo data:
///
///     VibeAirbag --render-ui DIR        PNG of each tab + menu bar icons
///     VibeAirbag --render-demo OUT.gif  captioned demo animation
///
/// Uses a throw-away data dir, demo agents and a demo project in /tmp; never touches real configs.
@MainActor
enum UIRender {
    struct Frame {
        let image: CGImage
        let hold: Double
    }

    // MARK: Entry points

    static func runPNGs(outputDir: String) -> Int32 {
        run { model, project in
            let out = URL(fileURLWithPath: outputDir)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            await Script.lockAndQueue(model, project)
            save(render(model, tab: .monitor, caption: nil), to: out.appendingPathComponent("monitor-queuing.png"))
            save(render(model, tab: .rewind, caption: nil), to: out.appendingPathComponent("rewind.png"))
            save(render(model, tab: .setup, caption: nil), to: out.appendingPathComponent("setup.png"))
            for (name, phase) in [("icon-idle", AirbagPhase.idle), ("icon-armed", .armed), ("icon-queuing", .queuing), ("icon-tripped", .tripped)] {
                let img = StatusBarLabel.icon(for: phase)
                if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: out.appendingPathComponent("\(name).png"))
                }
            }
            await Script.releaseAll(model, project)
            await Script.tugOfWar(model, project)
            save(render(model, tab: .monitor, caption: nil), to: out.appendingPathComponent("monitor-tripped.png"))
            print("rendered to \(out.path)")
        }
    }

    static func runDemoGIF(output: String) -> Int32 {
        run { model, p in
            var frames: [Frame] = []
            @MainActor func shot(_ tab: PopoverTab, _ caption: String, hold: Double) {
                if let img = render(model, tab: tab, caption: caption) { frames.append(Frame(image: img, hold: hold)) }
            }

            shot(.monitor, "4 AI coding agents, one repo. VibeAirbag is armed.", hold: 2.2)

            _ = await model.handle(Script.req("acquire", agent: "claude-code:7f3a", file: p.cart), ConnectionContext())
            shot(.monitor, "Claude Code locks CartService.swift. An APFS snapshot is taken first.", hold: 2.4)

            Task { _ = await model.handle(Script.req("acquire", agent: "qwen-code:5ad7", file: p.cart), ConnectionContext()) }
            try? await Task.sleep(for: .milliseconds(1300))
            shot(.monitor, "Qwen Code wants the same file. It waits in line instead of overwriting.", hold: 2.6)

            try? Data("// checkout v2 (claude)\n".utf8).write(to: URL(fileURLWithPath: p.cart))
            _ = await model.handle(Script.req("release", agent: "claude-code:7f3a", file: p.cart), ConnectionContext())
            try? await Task.sleep(for: .milliseconds(250))
            shot(.monitor, "Claude finishes, Qwen goes next. No lost edits.", hold: 2.4)
            _ = await model.handle(Script.req("release", agent: "qwen-code:5ad7", file: p.cart), ConnectionContext())

            await Script.tugOfWar(model, p)
            shot(.monitor, "Codex and Gemini keep reverting each other. Airbag Deployed: every edit stops.", hold: 3.4)

            shot(.rewind, "Every edit was snapshotted. One click rewinds any file.", hold: 2.8)

            model.resetAirbag()
            shot(.setup, "One-click hooks for Claude Code, Qwen, Qoder, Devin. MCP for the rest.", hold: 2.8)
            shot(.monitor, "Reset, and keep shipping. 100% local.", hold: 2.4)

            writeGIF(frames, to: URL(fileURLWithPath: output))
            print("wrote \(output) (\(frames.count) frames)")
        }
    }

    /// Live demo inside the running app: demo agents, a tug-of-war that trips and is reset,
    /// then one agent holding a file while another waits.
    static func liveDemo(_ model: AppModel) async {
        let p = makeDemoProject(model, root: URL(fileURLWithPath: "/tmp/vibeairbag-live-demo"))
        try? await Task.sleep(for: .seconds(1))
        await Script.tugOfWar(model, p)
        try? await Task.sleep(for: .milliseconds(400))
        model.resetAirbag()
        _ = await model.handle(Script.req("acquire", agent: "claude-code:7f3a", file: p.cart), ConnectionContext())
        try? Data("// checkout v2\n".utf8).write(to: URL(fileURLWithPath: p.cart))
        Task { _ = await model.handle(Script.req("acquire", agent: "qwen-code:5ad7", file: p.cart), ConnectionContext()) }
        if CommandLine.arguments.contains("--demo-tripped") {
            try? await Task.sleep(for: .milliseconds(300))
            _ = await model.handle(Script.req("release", agent: "claude-code:7f3a", file: p.cart), ConnectionContext())
            await Script.tugOfWar(model, p)
        }
    }

    /// A paced version of the demo for recording the real window (`--demo-animate`): every
    /// step happens in the live app, with pauses long enough to read.
    static func animatedDemo(_ model: AppModel) async {
        func pane(_ item: SidebarItem) { NotificationCenter.default.post(name: .showPane, object: item) }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        let p = makeDemoProject(model, root: URL(fileURLWithPath: "/tmp/vibeairbag-live-demo"))
        pane(.overview)
        await wait(3.0)
        // Claude Code takes the file (snapshot first), Qwen Code asks for the same one and waits.
        _ = await model.handle(Script.req("acquire", agent: "claude-code:7f3a", file: p.cart), ConnectionContext())
        await wait(2.0)
        Task { _ = await model.handle(Script.req("acquire", agent: "qwen-code:5ad7", file: p.cart), ConnectionContext()) }
        await wait(2.5)
        pane(.locks)
        await wait(4.0)
        // Claude finishes; Qwen goes next.
        try? Data("// checkout v2 (claude)\n".utf8).write(to: URL(fileURLWithPath: p.cart))
        _ = await model.handle(Script.req("release", agent: "claude-code:7f3a", file: p.cart), ConnectionContext())
        await wait(2.5)
        _ = await model.handle(Script.req("release", agent: "qwen-code:5ad7", file: p.cart), ConnectionContext())
        pane(.overview)
        await wait(1.5)
        // Codex and Gemini fight over Theme.swift until the airbag deploys.
        for i in 0..<8 {
            let agent = i % 2 == 0 ? "codex:91c2" : "gemini-cli:44b0"
            let r = await model.handle(Script.req("acquire", agent: agent, file: p.theme), ConnectionContext())
            guard r.status == 200 else { break }
            try? Data((i % 2 == 0 ? "let theme = .dark\n" : "let theme = .light\n").utf8).write(to: URL(fileURLWithPath: p.theme))
            _ = await model.handle(Script.req("release", agent: agent, file: p.theme), ConnectionContext())
            await wait(0.7)
        }
        await wait(4.0)
        pane(.rewind)
        await wait(3.5)
        pane(.overview)
        await wait(1.0)
        model.resetAirbag()
        await wait(3.0)
    }

    // MARK: Demo world

    struct Project {
        let root: String
        let cart: String
        let theme: String
    }

    private static func run(_ body: @escaping @MainActor (AppModel, Project) async -> Void) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let tmp = URL(fileURLWithPath: "/tmp/vibeairbag-demo-\(getpid())")
        var options = LaunchOptions.parse(["VibeAirbag", "--no-notify", "--preferred-port", "49260"], env: [:])
        options.dataDir = tmp.appendingPathComponent("data")
        let model = AppModel(options: options)
        model.start()

        let project = makeDemoProject(model, root: tmp)

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            await body(model, project)
            try? FileManager.default.removeItem(at: tmp)
            exit(0)
        }
        app.run()
        return 0
    }

    /// Demo repo under `root`, shown as ~/code/shop-app, plus four demo agents.
    @discardableResult
    static func makeDemoProject(_ model: AppModel, root base: URL) -> Project {
        let root = base.appendingPathComponent("shop-app").path
        let project = Project(root: root,
                              cart: (root as NSString).appendingPathComponent("Sources/CartService.swift"),
                              theme: (root as NSString).appendingPathComponent("Sources/Theme.swift"))
        try? FileManager.default.createDirectory(atPath: (project.cart as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? Data("// checkout v1\n".utf8).write(to: URL(fileURLWithPath: project.cart))
        try? Data("let theme = .system\n".utf8).write(to: URL(fileURLWithPath: project.theme))
        if let canonical = canonicalPath(root) {
            displayPathAliases = [(canonical, "~/code/shop-app"), (root, "~/code/shop-app")]
        }

        let started = Date()
        model.monitor.showDemoAgents([
            AgentProcess(pid: 41207, kind: .claudeCode, executable: "", cwd: root, isStopped: false,
                         startedAt: started.addingTimeInterval(-47 * 60), gitBranch: "feat/checkout"),
            AgentProcess(pid: 41388, kind: .qwenCode, executable: "", cwd: root, isStopped: false,
                         startedAt: started.addingTimeInterval(-22 * 60), gitBranch: "feat/checkout"),
            AgentProcess(pid: 42019, kind: .codex, executable: "", cwd: root, isStopped: false,
                         startedAt: started.addingTimeInterval(-9 * 60), gitBranch: "main"),
            AgentProcess(pid: 42377, kind: .gemini, executable: "", cwd: root, isStopped: false,
                         startedAt: started.addingTimeInterval(-4 * 60), gitBranch: "main"),
        ])
        return project
    }

    enum Script {
        static func req(_ endpoint: String, agent: String, file: String) -> HTTPRequest {
            HTTPRequest(method: "GET", path: "/" + endpoint, query: ["agent": agent, "file": file, "timeout": "30"], headers: [:])
        }

        static func lockAndQueue(_ model: AppModel, _ p: Project) async {
            _ = await model.handle(req("acquire", agent: "claude-code:7f3a", file: p.cart), ConnectionContext())
            await model.snapshots.capture(path: p.theme, agent: "codex:91c2")
            Task { _ = await model.handle(req("acquire", agent: "qwen-code:5ad7", file: p.cart), ConnectionContext()) }
            try? await Task.sleep(for: .milliseconds(1200))
        }

        static func releaseAll(_ model: AppModel, _ p: Project) async {
            _ = await model.handle(req("release", agent: "claude-code:7f3a", file: p.cart), ConnectionContext())
            try? await Task.sleep(for: .milliseconds(200))
            _ = await model.handle(req("release", agent: "qwen-code:5ad7", file: p.cart), ConnectionContext())
        }

        /// Codex and Gemini write opposite versions until the breaker trips.
        static func tugOfWar(_ model: AppModel, _ p: Project) async {
            for i in 0..<8 {
                let agent = i % 2 == 0 ? "codex:91c2" : "gemini-cli:44b0"
                let r = await model.handle(req("acquire", agent: agent, file: p.theme), ConnectionContext())
                guard r.status == 200 else { return }
                try? Data((i % 2 == 0 ? "let theme = .dark\n" : "let theme = .light\n").utf8).write(to: URL(fileURLWithPath: p.theme))
                _ = await model.handle(req("release", agent: agent, file: p.theme), ConnectionContext())
            }
        }
    }

    // MARK: Rendering

    /// Popover (optionally under a caption + mock menu bar), rendered at 2x then scaled to 1.5x.
    static func render(_ model: AppModel, tab: PopoverTab, caption: String?) -> CGImage? {
        let content = VStack(spacing: 0) {
            if let caption { DemoChrome(model: model, caption: caption) }
            MenuContentView(initialTab: tab)
                .environment(model)
        }
        .background(Color(nsColor: .windowBackgroundColor))

        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: .aqua)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let full = rep.cgImage else { return nil }

        let scale = 1.5 / max(1, window.backingScaleFactor)
        let w = Int(CGFloat(full.width) * scale), h = Int(CGFloat(full.height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return full }
        ctx.interpolationQuality = .high
        ctx.draw(full, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func save(_ image: CGImage?, to url: URL) {
        guard let image else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// All frames share the largest frame's size (top-aligned on the window background).
    private static func writeGIF(_ frames: [Frame], to url: URL) {
        let width = frames.map(\.image.width).max() ?? 0
        let height = frames.map(\.image.height).max() ?? 0
        guard width > 0, let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil)
        else { return }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let bg = CGColor(red: 0.925, green: 0.925, blue: 0.925, alpha: 1)
        for frame in frames {
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { continue }
            ctx.setFillColor(bg)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.draw(frame.image, in: CGRect(x: 0, y: height - frame.image.height, width: frame.image.width, height: frame.image.height))
            guard let image = ctx.makeImage() else { continue }
            CGImageDestinationAddImage(dest, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frame.hold]] as CFDictionary)
        }
        CGImageDestinationFinalize(dest)
    }
}

/// Mock menu bar (with the real status item) and a caption, for the demo GIF.
private struct DemoChrome: View {
    let model: AppModel
    let caption: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Spacer()
                Image(systemName: "wifi").foregroundStyle(.secondary)
                Image(systemName: "battery.75percent").foregroundStyle(.secondary)
                StatusBarLabel(model: model)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                Text("9:41").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Color(white: 0.96))

            Text(caption)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(red: 0.11, green: 0.12, blue: 0.15))
        }
        .frame(width: MenuContentView.width)
    }
}
