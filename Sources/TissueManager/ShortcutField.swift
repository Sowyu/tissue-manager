import Carbon
import SwiftUI

/// Shows a shortcut as key caps. Click it and press new keys to change it.
struct ShortcutField: View {
    let command: Command
    let prefs: Preferences
    @Binding var recording: Command?

    @State private var hovering = false

    private var shortcut: Shortcut? { prefs.settings.shortcuts[command.id] }
    private var isRecording: Bool { recording == command }

    var body: some View {
        HStack(spacing: 8) {
            if prefs.taken.contains(command.id) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("Another app is using these keys.")
            }
            if hovering, shortcut != nil, !isRecording {
                Button("Remove shortcut", systemImage: "xmark.circle.fill") { prefs.settings.shortcuts[command.id] = nil }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Button { recording = isRecording ? nil : command } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel("\(command.title): \(shortcut?.caps.joined(separator: " ") ?? "none")")
        }
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var label: some View {
        if isRecording {
            Text("Type keys").font(.callout).foregroundStyle(Color.accentColor).frame(height: 24).padding(.horizontal, 10)
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 1.5) }
        } else if let shortcut {
            HStack(spacing: 4) { ForEach(shortcut.caps, id: \.self) { KeyCap(text: $0) } }
        } else {
            Text("Add").font(.callout).foregroundStyle(.secondary).frame(height: 24).padding(.horizontal, 10)
                .background(.white.opacity(0.05), in: .rect(cornerRadius: 7))
        }
    }

}

/// Listens for the new keys of whichever shortcut is being recorded. One for the whole page, so going straight from one
/// field to the next never turns the old shortcuts back on in between.
struct ShortcutRecorder: ViewModifier {
    let prefs: Preferences
    @Binding var recording: Command?
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onChange(of: recording) { recording == nil ? stop() : listen() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in recording = nil }
            .onDisappear { recording = nil; stop() }
    }

    private func listen() {
        guard monitor == nil else { return }
        Hotkeys.pause()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let recording { record(event, for: recording) }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        prefs.taken = Hotkeys.resume(prefs.settings)
    }

    private func record(_ event: NSEvent, for command: Command) {
        let key = Int(event.keyCode)
        let flags: [(NSEvent.ModifierFlags, Int)] = [(.command, cmdKey), (.option, optionKey), (.control, controlKey), (.shift, shiftKey)]
        let modifiers = flags.reduce(0) { event.modifierFlags.contains($1.0) ? $0 | $1.1 : $0 }
        if modifiers == 0, key == kVK_Escape { recording = nil; return }
        if modifiers == 0, key == kVK_Delete { prefs.settings.shortcuts[command.id] = nil; recording = nil; return }
        // A bare letter, or Shift and a letter, would swallow ordinary typing everywhere.
        guard modifiers & ~shiftKey != 0 || Shortcut.isFunctionKey(key) else { NSSound.beep(); return }
        let new = Shortcut(key: key, modifiers: modifiers)
        var all = prefs.settings.shortcuts
        // One set of keys does one thing: the newest wins.
        for (id, old) in all where old == new { all[id] = nil }
        all[command.id] = new
        prefs.settings.shortcuts = all
        recording = nil
    }
}

struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, text.count > 1 ? 8 : 0)
            .frame(minWidth: 24, minHeight: 24)
            .foregroundStyle(.secondary)
            .background(.white.opacity(0.08), in: .rect(cornerRadius: 7))
    }
}
