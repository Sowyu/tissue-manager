import AppKit
import SwiftTerm

/// The look of the terminal, read from Ghostty's config so both terminals match.
/// Every property starts at its fallback and keeps it when the config omits or garbles the key.
struct GhosttyConfig {
    private(set) var background = RGB(0x282C34)
    private(set) var foreground = RGB(0xFFFFFF)
    private(set) var cursor: RGB?
    private(set) var cursorText: RGB?
    private(set) var selectionBackground: RGB?
    private(set) var selectionForeground: RGB?
    private(set) var palette: [RGB] = [
        0x1D1F21, 0xCC6666, 0xB5BD68, 0xF0C674, 0x81A2BE, 0xB294BB, 0x8ABEB7, 0xC5C8C6,
        0x666666, 0xD54E53, 0xB9CA4A, 0xE7C547, 0x7AA6DA, 0xC397D8, 0x70C0B1, 0xEAEAEA,
    ].map(RGB.init)
    /// The first one listed; Ghostty treats the rest as fallbacks.
    private(set) var fontFamily: String?
    private(set) var fontSize: CGFloat = 13
    private(set) var padding = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    private(set) var cursorBlinks = true

    private static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/ghostty")

    static func load() -> GhosttyConfig {
        let text = (try? String(contentsOf: folder.appending(path: "config"), encoding: .utf8)) ?? ""
        return GhosttyConfig(parsing: text, theme: theme(named:))
    }

    /// `theme` finds the text of a theme by its name.
    init(parsing text: String, theme: (String) -> String? = { _ in nil }) {
        let lines = Self.settings(in: text)
        // The config's own colours win over its theme's, whichever comes first.
        if let name = lines.last(where: { $0.key == "theme" })?.value, let themed = theme(Self.darkSide(of: name)) {
            for line in Self.settings(in: themed) { apply(line.value, for: line.key) }
        }
        for line in lines { apply(line.value, for: line.key) }
    }

    private static func settings(in text: String) -> [(key: String, value: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard !line.drop(while: \.isWhitespace).hasPrefix("#") else { return nil }
            let pair = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return pair.count == 2 ? (pair[0], pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))) : nil
        }
    }

    /// `light:Rose Pine Dawn,dark:Rose Pine` picks the dark one; a plain name is just itself.
    private static func darkSide(of theme: String) -> String {
        let sides = theme.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return sides.first { $0.hasPrefix("dark:") }.map { String($0.dropFirst(5)) } ?? theme
    }

    /// A theme is a file: one of yours, or one that comes with Ghostty.
    private static func theme(named name: String) -> String? {
        let bundled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.mitchellh.ghostty")?.appending(path: "Contents/Resources/ghostty/themes")
        let places = name.hasPrefix("/") ? [URL(filePath: name)] : [folder.appending(path: "themes"), bundled].compactMap { $0?.appending(path: name) }
        return places.lazy.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.first
    }

    var font: NSFont {
        // Shell prompts often use symbols only a Nerd Font has, so one of those is worth trying first.
        [fontFamily, "CaskaydiaCove Nerd Font", "JetBrainsMono Nerd Font"].lazy.compactMap { $0.flatMap { NSFont(name: $0, size: fontSize) } }.first
            ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    private mutating func apply(_ value: String, for key: String) {
        switch key {
        case "background": background = RGB(hex: value) ?? background
        case "foreground": foreground = RGB(hex: value) ?? foreground
        case "cursor-color": cursor = RGB(hex: value)
        case "cursor-text": cursorText = RGB(hex: value)
        case "selection-background": selectionBackground = RGB(hex: value)
        case "selection-foreground": selectionForeground = RGB(hex: value)
        case "palette": applyPaletteEntry(value)
        case "font-family": fontFamily = value.isEmpty ? nil : fontFamily ?? value
        case "font-size": if let size = Double(value), size > 0 { fontSize = size }
        case "window-padding-x": if let (left, right) = Self.paddingPair(value) { (padding.left, padding.right) = (left, right) }
        case "window-padding-y": if let (top, bottom) = Self.paddingPair(value) { (padding.top, padding.bottom) = (top, bottom) }
        case "cursor-style-blink": cursorBlinks = value != "false"
        default: break
        }
    }

    /// `3=#f3c845`
    private mutating func applyPaletteEntry(_ value: String) {
        let parts = value.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let index = Int(parts[0]), palette.indices.contains(index), let color = RGB(hex: parts[1])
        else { return }
        palette[index] = color
    }

    /// `10` for both sides, or `10,12` for left,right (top,bottom).
    private static func paddingPair(_ value: String) -> (CGFloat, CGFloat)? {
        let sides = value.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard let first = sides.first, let last = sides.last, sides.allSatisfy({ $0 >= 0 }) else { return nil }
        return (first, last)
    }
}

/// An opaque sRGB colour, convertible to what AppKit and SwiftTerm each want.
struct RGB: Equatable {
    let value: UInt32

    init(_ value: UInt32) { self.value = value }

    /// `#25272b` or `25272b`
    init?(hex: String) {
        var digits = String(hex.hasPrefix("#") ? hex.dropFirst() : hex[...])
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.value = value
    }

    private func channel(_ shift: UInt32) -> UInt32 { (value >> shift) & 0xFF }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(channel(16)) / 255, green: CGFloat(channel(8)) / 255, blue: CGFloat(channel(0)) / 255, alpha: 1)
    }

    var terminalColor: SwiftTerm.Color {
        SwiftTerm.Color(red8: UInt16(channel(16)), green8: UInt16(channel(8)), blue8: UInt16(channel(0)))
    }

    var isDark: Bool {
        0.299 * Double(channel(16)) + 0.587 * Double(channel(8)) + 0.114 * Double(channel(0)) < 128
    }
}
