import AppKit

/// The current settings, in the units the drawing and layout code works in. Main thread only.
enum Config {
    static var now = Settings.load()

    static var workspaceCount: Int { now.workspaceCount }
    static var wrapsWorkspaces: Bool { now.wrapsWorkspaces }

    static var gap: CGFloat { now.gap }
    static var topGap: CGFloat { now.topGap }
    static var widthPresets: [CGFloat] { now.widthPresets.map { CGFloat($0) } }
    static var newColumnWidth: CGFloat { now.newColumnWidth }

    static var borderWidth: CGFloat { now.borderWidth }
    /// The border overlaps its window by half a point so no wallpaper shows between them.
    static let borderOverlap: CGFloat = 0.5
    /// Runs from the top-left corner to the bottom-right.
    static var borderGradient: [CGColor] { [now.borderStart.cgColor, now.borderEnd.cgColor] }
    static var hoverColor: CGColor { now.hoverColor.cgColor }
    static var idleBorderColor: CGColor { now.idleColor.cgColor }

    // A swipe across this much of the trackpad moves the view by one screen.
    static var columnTravel: Double { 0.36 / now.columnSpeed }
    static var workspaceTravel: Double { 0.42 / now.workspaceSpeed }
    static var overviewTravel: Double { 0.36 / now.overviewSpeed }

    static var springResponse: Double { now.glide }
}
