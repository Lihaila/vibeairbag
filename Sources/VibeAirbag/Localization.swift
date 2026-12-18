import AppKit
import Foundation

/// UI strings. Keys are the English text; translations live in
/// Resources/Localizations/<lang>.lproj/Localizable.strings (zh-Hans, ja, ko).
/// SwiftUI literals (`Text("Overview")`, `Button("Rewind")`) are looked up in the same table
/// automatically; everything built at run time goes through `L`.
func L(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

/// Format keys use `%@` for every argument: `L("Kill %@?", name)`.
func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: L(key), locale: Locale.current, arguments: args)
}

/// The app's display language: the macOS setting, or an override chosen in Settings.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, zhHans = "zh-Hans", ja, ko

    var id: String { rawValue }

    /// Each language names itself, so it can be found from any language.
    var label: String {
        switch self {
        case .system: L("Same as macOS")
        case .en: "English"
        case .zhHans: "简体中文"
        case .ja: "日本語"
        case .ko: "한국어"
        }
    }

    static var current: AppLanguage {
        guard let list = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String],
              let first = list.first else { return .system }
        return AppLanguage(rawValue: first) ?? .system
    }

    /// Stores the override (or removes it) and relaunches, the only way AppKit re-reads it.
    @MainActor func applyAndRelaunch() {
        let defaults = UserDefaults.standard
        if self == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([rawValue], forKey: "AppleLanguages")
        }
        defaults.synchronize()
        // Quit first so the new instance gets the same port back, then reopen after a beat.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}
