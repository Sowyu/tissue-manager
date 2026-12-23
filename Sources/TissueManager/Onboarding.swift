import Combine
import SwiftUI

/// The first-run tour: what this is, the two permissions, and a chance to try each gesture for real.
@MainActor @Observable
final class Tour {
    enum Page: Int { case welcome, permissions, practice, done }
    enum Trick: CaseIterable { case columns, workspaces, overview, terminal }

    var page: Page {
        didSet { UserDefaults.standard.set(page.rawValue, forKey: Tour.pageKey) }
    }
    var canMove = AXIsProcessTrusted()
    var canCapture = CGPreflightScreenCaptureAccess()
    private(set) var learned: Set<Trick> = []

    private static let pageKey = "tourPage"

    /// Picks up where it left off, because allowing Screen Recording restarts the app halfway through.
    init() { page = Page(rawValue: UserDefaults.standard.integer(forKey: Tour.pageKey)) ?? .welcome }

    static var isFinished: Bool { UserDefaults.standard.integer(forKey: pageKey) > Page.done.rawValue }
    static func finish() { UserDefaults.standard.set(Page.done.rawValue + 1, forKey: pageKey) }

    func learn(_ trick: Trick) {
        guard page == .practice else { return }
        withAnimation(.smooth(duration: 0.3)) { _ = learned.insert(trick) }
    }
}

/// A floating glass card, above the stage so it stays put while you practise.
@MainActor
final class TourWindow: NSPanel {
    let tour = Tour()

    init(onClose: @escaping () -> Void) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 480, height: 520), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces]
        contentView = NSHostingView(rootView: TourView(tour: tour, close: onClose))
        center()
    }

    override var canBecomeKey: Bool { true }
}

private struct TourView: View {
    @Bindable var tour: Tour
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch tour.page {
                case .welcome: Welcome()
                case .permissions: Permissions(tour: tour)
                case .practice: Practice(tour: tour)
                case .done: Done()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.blurReplace)
            footer
        }
        .padding(28)
        .foregroundStyle(.white)
        .frame(width: 480, height: 520)
        .glassEffect(.regular.tint(.black.opacity(0.45)), in: .rect(cornerRadius: 32))
        .environment(\.colorScheme, .dark)
    }

    private var footer: some View {
        HStack {
            HStack(spacing: 6) {
                ForEach(0..<4) { i in
                    Capsule().fill(.white.opacity(i == tour.page.rawValue ? 0.9 : 0.25)).frame(width: i == tour.page.rawValue ? 18 : 6, height: 6)
                }
            }
            Spacer()
            if tour.page.rawValue > 0 { Button("Back") { go(-1) }.buttonStyle(.glass) }
            Button(title) { tour.page == .done ? close() : go(1) }
                .buttonStyle(.glassProminent)
                .tint(Palette.accent)
                .keyboardShortcut(.defaultAction)
                .disabled(tour.page == .permissions && !tour.canMove)
        }
        .controlSize(.large)
    }

    private var title: String {
        switch tour.page {
        case .welcome: "Get started"
        case .permissions: "Continue"
        case .practice: tour.learned.count == Tour.Trick.allCases.count ? "Continue" : "Skip practice"
        case .done: "Finish"
        }
    }

    private func go(_ step: Int) {
        withAnimation(.smooth(duration: 0.35)) { tour.page = Tour.Page(rawValue: tour.page.rawValue + step) ?? .done }
    }
}

/// The tour's colours, taken from the app icon.
private enum Palette {
    static let accent = Color(red: 0.8333, green: 0.6805, blue: 1)
    static let ring = LinearGradient(colors: [Color(red: 0.9957, green: 0.7949, blue: 0.9449), accent], startPoint: .topLeading, endPoint: .bottomTrailing)
}

private struct Heading: View {
    let title: String, text: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 24, weight: .semibold))
            Text(text).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Welcome: View {
    var body: some View {
        VStack(spacing: 28) {
            Strip()
            Heading(title: "Welcome to Tissue Manager", text: "Your windows sit side by side on one long strip. Swipe along it, or switch between five workspaces.")
        }
    }
}

/// Five little windows gliding past, one column at a time.
private struct Strip: View {
    @State private var focused = 1

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<5) { i in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.white.opacity(i == focused ? 0.2 : 0.09))
                    .overlay { if i == focused { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.ring, lineWidth: 3) } }
                    .frame(width: 150, height: 150)
            }
        }
        .offset(x: CGFloat(2 - focused) * 160)
        .frame(width: 424)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15), .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .task {
            for next in [2, 3, 2, 1].cycled() {
                try? await Task.sleep(for: .seconds(1.4))
                if Task.isCancelled { return }
                withAnimation(.smooth(duration: 0.45)) { focused = next }
            }
        }
        .accessibilityHidden(true)
    }
}

private extension Array {
    func cycled() -> AnySequence<Element> {
        AnySequence { var i = -1; return AnyIterator { i += 1; return self[i % self.count] } }
    }
}

private struct Permissions: View {
    let tour: Tour

    var body: some View {
        VStack(spacing: 24) {
            Heading(title: "Two permissions", text: "macOS asks you to turn these on yourself. Nothing leaves your Mac.")
            VStack(spacing: 10) {
                row("Accessibility", "Moves and resizes your windows.", granted: tour.canMove) {
                    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                }
                row("Screen Recording", "Draws the animations and the overview. Tissue Manager restarts by itself once it's on.", granted: tour.canCapture) {
                    CGRequestScreenCaptureAccess()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            }
        }
    }

    private func row(_ title: String, _ text: String, granted: Bool, allow: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.accent)
            } else {
                Button("Allow", action: allow).buttonStyle(.glass)
            }
        }
        .padding(16)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 18))
    }
}

private struct Practice: View {
    let tour: Tour
    @State private var clashes = SystemSwipes.clash(with: Config.now)
    /// So the warning goes as soon as it's sorted out in System Settings.
    private let recheck = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 18) {
            Heading(title: "Try it now", text: "Each one ticks off when you do it.")
            VStack(spacing: 8) {
                row(.columns, "arrow.left.and.right", "\(fingers(Config.now.swipeFingers)) sideways", "Move along the strip")
                row(.workspaces, "arrow.up.and.down", "\(fingers(Config.now.swipeFingers)) up or down", "Change workspace")
                row(.overview, "rectangle.grid.1x2", "\(fingers(Config.now.overviewFingers)) up", keys(.overview, "Or press") ?? "See everything, drag windows around")
                row(.terminal, "terminal", "Drop-down terminal", keys(.terminal, "Press") ?? "Give it a shortcut in Settings")
            }
            if clashes { warning }
        }
        .onReceive(recheck) { _ in withAnimation(.smooth(duration: 0.3)) { clashes = SystemSwipes.clash(with: Config.now) } }
    }

    private var warning: some View {
        HStack(spacing: 12) {
            Text("macOS uses these swipes too. Under More Gestures, turn off Mission Control and the full-screen swipe, or give them other fingers.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Open") { NSWorkspace.shared.open(SystemSwipes.settingsPage) }.buttonStyle(.glass)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.ring, lineWidth: 1) }
    }

    private func fingers(_ count: Int) -> String { ([3: "Three", 4: "Four", 5: "Five"][count] ?? "\(count)") + " fingers" }

    private func keys(_ command: Command, _ verb: String) -> String? {
        Config.now.shortcuts[command.id].map { "\(verb) \($0.caps.joined(separator: " "))" }
    }

    private func row(_ trick: Tour.Trick, _ symbol: String, _ title: String, _ text: String) -> some View {
        let done = tour.learned.contains(trick)
        return HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
            Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.system(size: 17)).foregroundStyle(done ? Palette.accent : .white.opacity(0.3))
                .contentTransition(.symbolEffect(.replace))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.white.opacity(done ? 0.12 : 0.07), in: .rect(cornerRadius: 16))
    }
}

private struct Done: View {
    var body: some View {
        VStack(spacing: 24) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            Heading(title: "You're set", text: "Settings and this tour are in the menu bar. If you hide the icon, open Tissue Manager again to get to them.")
        }
    }
}
