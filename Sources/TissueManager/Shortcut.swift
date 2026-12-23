import Carbon

enum Command: Hashable {
    case workspace(Int), nextWorkspace, previousWorkspace
    case send(Int), sendUp
    case focusLeft, focusRight, focusUp, focusDown
    case center, cycleWidth, toggleFloating, overview, terminal

    /// Names the command in saved settings, so these must not change.
    var id: String {
        switch self {
        case let .workspace(w): "workspace.\(w + 1)"
        case let .send(w): "send.\(w + 1)"
        default: "\(self)"
        }
    }

    var title: String {
        switch self {
        case let .workspace(w): "Go to workspace \(w + 1)"
        case .nextWorkspace: "Next workspace"
        case .previousWorkspace: "Previous workspace"
        case let .send(w): "Send window to workspace \(w + 1)"
        case .sendUp: "Send window one workspace up"
        case .focusLeft: "Focus left"
        case .focusRight: "Focus right"
        case .focusUp: "Focus up"
        case .focusDown: "Focus down"
        case .center: "Centre column"
        case .cycleWidth: "Cycle column width"
        case .toggleFloating: "Float or tile window"
        case .overview: "Overview"
        case .terminal: "Terminal"
        }
    }

    static let views: [Command] = [.overview, .terminal]
    static let windows: [Command] = [.focusLeft, .focusRight, .focusUp, .focusDown, .center, .cycleWidth, .toggleFloating]
    static func workspaces(_ count: Int) -> [Command] {
        [.nextWorkspace, .previousWorkspace] + (0..<count).map { .workspace($0) } + (0..<count).map { .send($0) } + [.sendUp]
    }
}

struct Shortcut: Codable, Hashable {
    var key: Int
    /// Carbon's modifier bits.
    var modifiers: Int

    static let hyper = controlKey | optionKey | shiftKey | cmdKey
    private static let moving = controlKey | optionKey
    private static let sending = controlKey | optionKey | shiftKey

    static let defaults: [String: Shortcut] = {
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        var out: [Command: Shortcut] = [
            .nextWorkspace: Shortcut(key: kVK_ANSI_RightBracket, modifiers: moving),
            .previousWorkspace: Shortcut(key: kVK_ANSI_LeftBracket, modifiers: moving),
            .sendUp: Shortcut(key: kVK_UpArrow, modifiers: sending),
            .focusLeft: Shortcut(key: kVK_LeftArrow, modifiers: moving),
            .focusRight: Shortcut(key: kVK_RightArrow, modifiers: moving),
            .focusUp: Shortcut(key: kVK_UpArrow, modifiers: moving),
            .focusDown: Shortcut(key: kVK_DownArrow, modifiers: moving),
            .center: Shortcut(key: kVK_ANSI_C, modifiers: moving),
            .cycleWidth: Shortcut(key: kVK_ANSI_R, modifiers: moving),
            .toggleFloating: Shortcut(key: kVK_ANSI_T, modifiers: moving),
            .overview: Shortcut(key: kVK_ANSI_O, modifiers: moving),
            .terminal: Shortcut(key: kVK_ANSI_Grave, modifiers: moving),
        ]
        for (i, key) in digits.enumerated() {
            out[.workspace(i)] = Shortcut(key: key, modifiers: moving)
            out[.send(i)] = Shortcut(key: key, modifiers: sending)
        }
        return Dictionary(uniqueKeysWithValues: out.map { ($0.key.id, $0.value) })
    }()

    /// The keys as separate caps. All four modifiers together read as Hyper.
    var caps: [String] {
        if modifiers & Shortcut.hyper == Shortcut.hyper { return ["Hyper", keyName] }
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & $0.0 != 0 }.map(\.1) + [keyName]
    }

    private static let named = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
                                       kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    static func isFunctionKey(_ key: Int) -> Bool { functionKeys.contains(key) }

    private var keyName: String {
        if let name = Shortcut.named[key] { return name }
        if let f = Shortcut.functionKeys.firstIndex(of: key) { return "F\(f + 1)" }
        return Shortcut.character(for: key) ?? "Key \(key)"
    }

    /// What the key types on the current keyboard layout.
    private static func character(for key: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(key), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}
