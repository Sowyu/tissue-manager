import AppKit
import Observation

/// Everything you can change. The values here are the defaults.
struct Settings: Codable, Equatable {
    struct RGB: Codable, Equatable {
        var red, green, blue: Double
        var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    }

    struct Rule: Codable, Equatable, Identifiable {
        var id = UUID()
        var bundle: String?
        var appName: String?
        /// Only windows whose title contains this; empty means all of them.
        var title = ""
        /// Counted from 1. nil leaves the window on the workspace you're on.
        var workspace: Int?
        /// nil decides by the kind of window.
        var floats: Bool?
    }

    // General
    var showsMenuBarIcon = true
    var checksForUpdates = true
    var animates = true
    /// Spring period in seconds. Lower is snappier; there is never any bounce.
    var glide = 0.25

    // Layout, in points
    var gap = 12.0
    /// From the top of the screen, so it includes the menu bar.
    var topGap = Settings.menuBarHeight + 12
    var newColumnWidth = 0.5
    var widthPresets = [0.25, 0.5, 0.75, 1]
    var workspaceCount = 5
    var wrapsWorkspaces = true

    // Border
    var showsBorder = true
    var borderWidth = 3.5
    var borderStart = RGB(red: 0.9957, green: 0.7949, blue: 0.9449)
    var borderEnd = RGB(red: 0.8333, green: 0.6805, blue: 1)
    var hoverColor = RGB(red: 0.8078, green: 0.9412, blue: 0.3725)
    var idleColor = RGB(red: 0.3412, green: 0.3529, blue: 0.3725)

    // Gestures. Speeds multiply how far a swipe carries.
    var swipes = true
    var naturalSwipes = true
    var swipeFingers = 3
    var overviewFingers = 4
    var columnSpeed = 1.0
    var workspaceSpeed = 1.0
    var overviewSpeed = 1.0

    // Overview: 0 leaves the wallpaper sharp.
    var overviewBlur = 1.0
    /// Between windows, in points on screen however small they get.
    var overviewGap = 18.0

    // Terminal, as shares of the screen
    var terminalWidth = 0.5
    var terminalHeight = 0.35
    var terminalTint = 0.82

    var shortcuts = Shortcut.defaults

    var rules: [Rule] = []

    func rule(bundle: String?, appName: String, title: String) -> Rule? {
        rules.first { r in
            (r.bundle == nil || r.bundle == bundle)
                && (r.appName == nil || appName.localizedCaseInsensitiveContains(r.appName!))
                && (r.title.isEmpty || title.localizedCaseInsensitiveContains(r.title))
        }
    }

    /// 0 when the menu bar hides itself on a screen without a notch.
    private static var menuBarHeight: Double {
        NSScreen.screens.first.map { Double($0.frame.maxY - $0.visibleFrame.maxY) } ?? 0
    }

    // MARK: Saving

    private static let key = "settings"

    /// Saved values laid over the defaults, so settings added in a later version simply start at their default.
    static func decode(_ data: Data) -> Settings {
        let defaults = Settings()
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(defaults),
              let all = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return defaults }
        func read(_ values: [String: Any]) -> Settings? {
            (try? JSONSerialization.data(withJSONObject: values)).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        }
        if let settings = read(all.merging(saved) { $1 }) { return settings }
        // Something in there doesn't fit. Leave that out and keep the rest.
        let good = saved.reduce(into: all) { kept, value in
            let tried = kept.merging([value.key: value.value]) { $1 }
            if read(tried) != nil { kept = tried }
        }
        return read(good) ?? defaults
    }

    static func load() -> Settings { UserDefaults.standard.data(forKey: key).map(decode) ?? Settings() }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Settings.key) }
    }
}

/// The settings as the window edits them. Each change takes effect at once.
@MainActor @Observable
final class Preferences {
    var settings = Config.now {
        didSet {
            guard settings != oldValue else { return }
            Config.now = settings
            onChange(oldValue)
            scheduleSave()
        }
    }
    /// Shortcuts another app already holds.
    var taken: Set<String> = []

    @ObservationIgnored var onChange: (_ old: Settings) -> Void = { _ in }
    @ObservationIgnored private var pendingSave: DispatchWorkItem?

    /// Dragging a slider changes a value many times a second; only the resting value is worth writing.
    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settings.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func flush() {
        pendingSave?.cancel()
        settings.save()
    }
}
