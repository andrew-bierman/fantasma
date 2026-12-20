import Foundation

extension Notification.Name {
    /// macOS system-wide appearance switch (system-provided distributed
    /// notification, not ours); Fantasma listens to retint theme pairs live.
    static let appleInterfaceThemeChanged = Notification.Name("AppleInterfaceThemeChangedNotification")
}
