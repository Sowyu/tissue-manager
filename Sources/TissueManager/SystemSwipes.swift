import Foundation

/// macOS has its own multi-finger swipes, on by default. With the same number of fingers, both would react.
enum SystemSwipes {
    private static let trackpads = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]

    /// Whether any swipe we use is also one of macOS's.
    static func clash(with settings: Settings) -> Bool {
        guard settings.swipes else { return false }
        return isOn(settings.swipeFingers, "Horiz") || isOn(settings.swipeFingers, "Vert") || isOn(settings.overviewFingers, "Vert")
    }

    private static func isOn(_ fingers: Int, _ direction: String) -> Bool {
        guard let name = [3: "Three", 4: "Four"][fingers] else { return false }
        return trackpads.contains { pad in
            CFPreferencesAppSynchronize(pad as CFString)
            return (CFPreferencesCopyAppValue("Trackpad\(name)Finger\(direction)SwipeGesture" as CFString, pad as CFString) as? Int ?? 0) != 0
        }
    }

    static let settingsPage = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")!
}
