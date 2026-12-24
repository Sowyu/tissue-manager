import Carbon

/// Global shortcuts through Carbon, which needs no event tap: nothing runs until one of these keys is pressed.
@MainActor
enum Hotkeys {
    private static var actions: [UInt32: Command] = [:]
    private static var registered: [EventHotKeyRef] = []
    private static var paused = false
    private static var onCommand: (Command) -> Void = { _ in }

    static func start(_ handler: @escaping (Command) -> Void) {
        onCommand = handler
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            // Carbon delivers on the main thread.
            MainActor.assumeIsolated { if let command = Hotkeys.actions[id.id] { Hotkeys.onCommand(command) } }
            return noErr
        }, 1, &pressed, nil, nil)
    }

    /// Replaces every shortcut. Returns the ids of those another app already holds.
    @discardableResult
    static func register(_ settings: Settings) -> Set<String> {
        clear()
        var taken: Set<String> = []
        guard !paused else { return taken }
        for (i, command) in (Command.views + Command.windows + Command.workspaces(settings.workspaceCount)).enumerated() {
            guard let shortcut = settings.shortcuts[command.id] else { continue }
            let id = UInt32(i + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(shortcut.key), UInt32(shortcut.modifiers), EventHotKeyID(signature: 0x54495353, id: id),
                                             GetApplicationEventTarget(), 0, &ref)
            guard status == noErr, let ref else { taken.insert(command.id); continue }
            actions[id] = command
            registered.append(ref)
        }
        return taken
    }

    /// Lets go of every shortcut, so a new one can be typed without setting off an old one.
    static func pause() {
        paused = true
        clear()
    }

    static func resume(_ settings: Settings) -> Set<String> {
        paused = false
        return register(settings)
    }

    private static func clear() {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        actions = [:]
    }
}
