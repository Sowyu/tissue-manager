import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// The settings window. It floats above the stage, so it stays put while your windows change behind it.
@MainActor
final class SettingsWindow: NSWindow {
    init(prefs: Preferences, updater: Updater, actions: SettingsActions) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 740, height: 620), styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Settings"
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        level = .floating
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = NSColor(white: 0.025, alpha: 1)
        contentMinSize = CGSize(width: 660, height: 460)
        contentView = NSHostingView(rootView: SettingsView(prefs: prefs, updater: updater, actions: actions))
        center()
    }
}

struct SettingsActions {
    var showTour: () -> Void
    var applyWidth: () -> Void
    var quit: () -> Void
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "General", shortcuts = "Shortcuts"
    case layout = "Layout", border = "Border", apps = "Apps"
    case gestures = "Gestures", overview = "Overview", terminal = "Terminal"

    static let groups: [(title: String, pages: [SettingsPage])] = [
        ("App", [.general, .shortcuts]), ("Windows", [.layout, .border, .apps]), ("Views", [.gestures, .overview, .terminal]),
    ]

    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "command"
        case .layout: "rectangle.split.3x1"
        case .border: "square"
        case .apps: "macwindow"
        case .gestures: "hand.draw"
        case .overview: "rectangle.grid.1x2"
        case .terminal: "terminal"
        }
    }

    /// What the search field finds on each page.
    private var words: String {
        switch self {
        case .general: "animate windows glide time speed motion open at login menu bar icon updates version reset quit"
        case .shortcuts: "keys hotkeys keyboard hyper " + (Command.views + Command.windows + Command.workspaces(9)).map(\.title).joined(separator: " ")
        case .layout: "gap spacing room at the top width columns new windows cycle workspaces number wrap first last"
        case .border: "colour color gradient width focused ring"
        case .apps: "rules float tile workspace title"
        case .gestures: "trackpad swipes fingers sensitivity direction natural three four"
        case .overview: "gap spacing background blur pointer windows colour color"
        case .terminal: "width height tint glass ghostty font colours"
        }
    }

    func matches(_ search: String) -> Bool {
        search.isEmpty || "\(rawValue) \(words)".localizedCaseInsensitiveContains(search)
    }
}

private struct SettingsView: View {
    @Bindable var prefs: Preferences
    let updater: Updater
    let actions: SettingsActions
    @State private var page = SettingsPage.general
    @State private var search = ""

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(page: $page, search: $search, showTour: actions.showTour)
            Hairline(vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) { content }
                    .padding(.horizontal, 24)
                    .padding(.top, 48)
                    .padding(.bottom, 28)
            }
            .id(page)
        }
        .ignoresSafeArea()
        .environment(\.settingsSearch, search)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .general: GeneralPage(settings: $prefs.settings, updater: updater, quit: actions.quit)
        case .shortcuts: ShortcutsPage(prefs: prefs)
        case .layout: LayoutPage(settings: $prefs.settings, applyWidth: actions.applyWidth)
        case .border: BorderPage(settings: $prefs.settings)
        case .apps: AppsPage(settings: $prefs.settings)
        case .gestures: GesturesPage(settings: $prefs.settings)
        case .overview: OverviewPage(settings: $prefs.settings)
        case .terminal: TerminalPage(settings: $prefs.settings)
        }
    }
}

private struct Sidebar: View {
    @Binding var page: SettingsPage
    @Binding var search: String
    let showTour: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(.system(size: 15, weight: .semibold)).padding(.leading, 12).padding(.bottom, 10)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $search).textFieldStyle(.plain)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 11)
            .frame(height: 29)
            .glassEffect(.regular, in: .capsule)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(SettingsPage.groups, id: \.title) { group in
                        let pages = group.pages.filter { $0.matches(search) }
                        if !pages.isEmpty {
                            Text(group.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 10).padding(.top, 14).padding(.bottom, 5)
                            ForEach(pages) { item($0) }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            Button(action: showTour) { label("Show Tour", "hand.wave") }.buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.top, 58)
        .padding(.bottom, 10)
        .frame(width: 190)
        .background(.white.opacity(0.035))
        // Typing a search opens the first page that has it.
        .onChange(of: search) {
            if !page.matches(search), let first = SettingsPage.groups.flatMap(\.pages).first(where: { $0.matches(search) }) { page = first }
        }
    }

    private func item(_ item: SettingsPage) -> some View {
        Button { page = item } label: {
            label(item.rawValue, item.symbol)
                .foregroundStyle(page == item ? .primary : .secondary)
                .background(.white.opacity(page == item ? 0.1 : 0), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(page == item ? .isSelected : [])
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 18)
            Text(title).font(.system(size: 13.5))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 29)
        .contentShape(.capsule)
    }
}

// MARK: Pages

private struct GeneralPage: View {
    @Binding var settings: Settings
    let updater: Updater
    let quit: () -> Void
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmsReset = false

    var body: some View {
        SettingsCard(title: "Motion") {
            SwitchRow(title: "Animate windows", text: "Glide between columns and workspaces instead of jumping.", isOn: $settings.animates)
            SliderRow("Glide time", value: $settings.glide, in: 0.1...0.6, step: 0.05) { $0.formatted(.number.precision(.fractionLength(2))) + " s" }
                .disabled(!settings.animates)
        }
        SettingsCard(title: "App") {
            SwitchRow(title: "Open at login", isOn: $opensAtLogin).onChange(of: opensAtLogin) { setLogin() }
            SwitchRow(title: "Menu bar icon", text: "When it's hidden, open Tissue Manager again to get to these settings.", isOn: $settings.showsMenuBarIcon)
        }
        SettingsCard(title: "Updates") {
            Row(title: "Version \(Updater.version)", text: updateText) {
                switch updater.state {
                case .checking, .installing: ProgressView().controlSize(.small)
                case let .available(release): Button("Update") { Task { await updater.install(release) } }
                default: Button("Check Now") { Task { await updater.check() } }
                }
            }
            SwitchRow(title: "Check automatically", text: "Once a day, on GitHub.", isOn: $settings.checksForUpdates)
        }
        SettingsCard(title: "Reset") {
            Row(title: "Reset all settings", text: "Shortcuts and app rules too. Your windows stay open.") { Button("Reset…") { confirmsReset = true } }
            Row(title: "Quit Tissue Manager", text: "Every window comes back on screen.") { Button("Quit", action: quit) }
        }
        .confirmationDialog("Reset all settings?", isPresented: $confirmsReset) {
            Button("Reset", role: .destructive) { settings = Settings() }
        }
    }

    private var updateText: String? {
        switch updater.state {
        case .idle: nil
        case .checking: "Checking…"
        case .upToDate: "This is the latest version."
        case let .available(release): "Version \(release.version) is out."
        case let .installing(release): "Installing \(release.version). It reopens by itself."
        case let .failed(why): why
        }
    }

    private func setLogin() {
        let service = SMAppService.mainApp
        guard opensAtLogin != (service.status == .enabled) else { return }
        do { if opensAtLogin { try service.register() } else { try service.unregister() } } catch { NSSound.beep() }
        opensAtLogin = service.status == .enabled
    }
}

private struct ShortcutsPage: View {
    let prefs: Preferences
    @State private var recording: Command?

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Click a shortcut and press the new keys. Esc cancels, Delete removes it. Hyper is ⌃⌥⇧⌘ together.")
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 6)
            card("Views", Command.views)
            card("Windows", Command.windows)
            card("Workspaces", Command.workspaces(prefs.settings.workspaceCount))
        }
        .modifier(ShortcutRecorder(prefs: prefs, recording: $recording))
    }

    private func card(_ title: String, _ commands: [Command]) -> some View {
        SettingsCard(title: title) {
            ForEach(commands, id: \.id) { command in
                Row(title: command.title) { ShortcutField(command: command, prefs: prefs, recording: $recording) }
            }
        }
    }
}

private struct LayoutPage: View {
    @Binding var settings: Settings
    let applyWidth: () -> Void
    private static let widths: [(String, Double)] = [("25%", 0.25), ("33%", 1.0 / 3), ("50%", 0.5), ("67%", 2.0 / 3), ("75%", 0.75), ("100%", 1)]

    var body: some View {
        SettingsCard(title: "Spacing") {
            SliderRow("Gap between windows", value: $settings.gap, in: 0...40, step: 2, format: SliderRow.points)
            SliderRow("Room at the top", value: $settings.topGap, in: 0...80, step: 1, format: SliderRow.points)
        }
        SettingsCard(title: "Column width") {
            Row(title: "New windows") { Switcher(selection: $settings.newColumnWidth, options: Self.widths) }
            Row(title: "Open windows", text: "The width above is for windows you open from now on.") { Button("Resize All", action: applyWidth) }
            Row(title: "Widths to cycle", text: cycleText) {
                HStack(spacing: 5) { ForEach(Self.widths, id: \.1) { preset($0, $1) } }
            }
        }
        SettingsCard(title: "Workspaces") {
            SliderRow("Number of workspaces", value: count, in: 2...9, step: 1, live: false) { "\(Int($0))" }
            SwitchRow(title: "Loop around", text: "Going past the last workspace brings you back to the first.", isOn: $settings.wrapsWorkspaces)
        }
    }

    private var cycleText: String {
        guard let keys = settings.shortcuts[Command.cycleWidth.id] else { return "Give Cycle column width a shortcut to use these." }
        return "\(keys.caps.joined(separator: " ")) steps through these."
    }

    private var count: Binding<Double> {
        Binding(get: { Double(settings.workspaceCount) }, set: { settings.workspaceCount = Int($0.rounded()) })
    }

    private func preset(_ name: String, _ width: Double) -> some View {
        let on = settings.widthPresets.contains(width)
        return Button {
            var presets = Set(settings.widthPresets)
            // Cycling needs at least one width to land on.
            if on, presets.count > 1 { presets.remove(width) } else { presets.insert(width) }
            settings.widthPresets = presets.sorted()
        } label: {
            Text(name).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? .white : .secondary)
                .frame(width: 44, height: 26)
                .background(on ? Color.accentColor : .white.opacity(0.07), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct BorderPage: View {
    @Binding var settings: Settings

    var body: some View {
        SettingsCard(title: "Focused window") {
            SwitchRow(title: "Show border", isOn: $settings.showsBorder)
            SliderRow("Width", value: $settings.borderWidth, in: 1...8, step: 0.5, format: SliderRow.points).disabled(!settings.showsBorder)
        }
        SettingsCard(title: "Gradient") {
            ColorRow(title: "Top left", rgb: $settings.borderStart)
            ColorRow(title: "Bottom right", rgb: $settings.borderEnd)
        }
        .disabled(!settings.showsBorder)
    }
}

private struct AppsPage: View {
    @Binding var settings: Settings

    var body: some View {
        SettingsCard(title: "App rules") {
            ForEach($settings.rules) { $rule in
                RuleRow(rule: $rule, workspaces: settings.workspaceCount) { rename(rule.id, to: $0) } remove: { settings.rules.removeAll { $0.id == rule.id } }
            }
            Row(title: "Add an app", text: "Choose where it opens, and whether it floats. Open windows follow too.") {
                Menu("Add") {
                    ForEach(running, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier!) { add(app.bundleIdentifier!) }
                    }
                    Divider()
                    Button("Other…", action: choose)
                }
                .fixedSize()
            }
        }
    }

    private var running: [NSRunningApplication] {
        let known = Set(settings.rules.compactMap(\.bundle))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier.map { !known.contains($0) } == true }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    private func rename(_ id: UUID, to title: String) {
        if let i = settings.rules.firstIndex(where: { $0.id == id }) { settings.rules[i].title = title }
    }

    private func add(_ bundle: String) { settings.rules.append(.init(bundle: bundle)) }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.level = .modalPanel
        if panel.runModal() == .OK, let bundle = panel.url.flatMap(Bundle.init(url:))?.bundleIdentifier { add(bundle) }
    }
}

private struct RuleRow: View {
    @Binding var rule: Settings.Rule
    let workspaces: Int
    let rename: (String) -> Void
    let remove: () -> Void
    /// Applied once it's typed out: a rule for "G" would move half your windows on the way to "GitHub".
    @State private var title = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 11) {
            Image(nsImage: icon).resizable().frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14)).lineLimit(1)
                TextField("Title contains", text: $title, prompt: Text("Any title")).labelsHidden().textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
                    .help("Only windows whose title contains this")
                    .focused($typing)
                    .onAppear { title = rule.title }
                    .onSubmit { rename(title) }
                    .onChange(of: typing) { if !typing { rename(title) } }
                    .onDisappear { rename(title) }
            }
            Spacer(minLength: 0)
            Picker("Mode", selection: $rule.floats) {
                Text("Automatic").tag(Bool?.none)
                Text("Tile").tag(Bool?.some(false))
                Text("Float").tag(Bool?.some(true))
            }
            .labelsHidden().fixedSize()
            Picker("Workspace", selection: $rule.workspace) {
                Text("Any workspace").tag(Int?.none)
                ForEach(1...workspaces, id: \.self) { Text("Workspace \($0)").tag(Int?.some($0)) }
            }
            .labelsHidden().fixedSize()
            Button("Remove", systemImage: "xmark", action: remove).labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.tertiary)
        }
        .rowStyle(matching: [name, rule.title])
    }

    private var url: URL? { rule.bundle.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) } }
    private var icon: NSImage { url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application) }
    private var name: String {
        url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? rule.appName?.capitalized ?? rule.bundle?.split(separator: ".").last.map(String.init) ?? "App"
    }
}

private struct GesturesPage: View {
    @Binding var settings: Settings

    var body: some View {
        SettingsCard(title: "Swipes") {
            SwitchRow(title: "Trackpad swipes", isOn: $settings.swipes)
            SwitchRow(title: "Natural direction", text: "Windows move the same way as your fingers.", isOn: $settings.naturalSwipes).disabled(!settings.swipes)
        }
        SettingsCard(title: "Fingers") {
            fingers("Columns and workspaces", $settings.swipeFingers, other: $settings.overviewFingers)
            fingers("Overview", $settings.overviewFingers, other: $settings.swipeFingers)
            if SystemSwipes.clash(with: settings) {
                Row(title: "macOS uses these swipes too", text: "Turn its own off under More Gestures, or pick other fingers here.") {
                    Button("Open") { NSWorkspace.shared.open(SystemSwipes.settingsPage) }
                }
            }
        }
        .disabled(!settings.swipes)
        SettingsCard(title: "Sensitivity") {
            speed("Between columns", $settings.columnSpeed)
            speed("Between workspaces", $settings.workspaceSpeed)
            speed("Into the overview", $settings.overviewSpeed)
        }
        .disabled(!settings.swipes)
    }

    private func speed(_ title: String, _ value: Binding<Double>) -> some View {
        SliderRow(title, value: value, in: 0.4...2.4, step: 0.2, format: SliderRow.times)
    }

    /// Both can't use the same number, so taking the other's swaps them.
    private func fingers(_ title: String, _ mine: Binding<Int>, other: Binding<Int>) -> some View {
        Row(title: title) {
            Switcher(selection: Binding(get: { mine.wrappedValue }, set: { new in
                if other.wrappedValue == new { other.wrappedValue = mine.wrappedValue }
                mine.wrappedValue = new
            }), options: [("Three", 3), ("Four", 4), ("Five", 5)])
        }
    }
}

private struct OverviewPage: View {
    @Binding var settings: Settings

    var body: some View {
        SettingsCard(title: "Background") {
            SliderRow("Blur", value: $settings.overviewBlur, in: 0...1.5, step: 0.1, format: SliderRow.percent)
        }
        SettingsCard(title: "Spacing") {
            SliderRow("Gap between windows", value: $settings.overviewGap, in: 6...40, step: 2, format: SliderRow.points)
        }
        SettingsCard(title: "Outlines") {
            ColorRow(title: "Window under the pointer", rgb: $settings.hoverColor)
            ColorRow(title: "Other windows", rgb: $settings.idleColor)
        }
    }
}

private struct TerminalPage: View {
    @Binding var settings: Settings
    private static let config = URL.homeDirectory.appending(path: ".config/ghostty/config")

    var body: some View {
        SettingsCard(title: "Size") {
            SliderRow("Width", value: $settings.terminalWidth, in: 0.25...1, step: 0.05, format: SliderRow.percent)
            SliderRow("Height", value: $settings.terminalHeight, in: 0.15...0.9, step: 0.05, format: SliderRow.percent)
        }
        SettingsCard(title: "Look") {
            SliderRow("Background tint", value: $settings.terminalTint, in: 0...1, step: 0.02, format: SliderRow.percent)
            Row(title: "Font and colours", text: "These come from your Ghostty config. Reopen Tissue Manager after changing it.") {
                Button("Open") { NSWorkspace.shared.open([Self.config], withApplicationAt: URL(filePath: "/System/Applications/TextEdit.app"), configuration: .init()) }
                    .disabled(!FileManager.default.fileExists(atPath: Self.config.path))
            }
        }
    }
}
