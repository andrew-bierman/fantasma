import AppKit
import UserNotifications

/// What to tell someone whose long command ended while they were elsewhere.
struct FinishNotice: Equatable {
    let title: String

    /// Nil when nothing needs saying. `notifyAfter` of 0 turns notices off.
    static func decide(exitCode: Int?, seconds: Double, notifyAfter: Int, isFocused: Bool) -> FinishNotice? {
        // 130 is Ctrl+C: the person stopped it themselves.
        guard notifyAfter > 0, seconds >= Double(notifyAfter), !isFocused, exitCode != 130 else { return nil }
        let elapsed = duration(seconds)
        guard let exitCode, exitCode != 0 else { return FinishNotice(title: "Finished after \(elapsed)") }
        return FinishNotice(title: "Failed with exit \(exitCode) after \(elapsed)")
    }

    /// "12s", "2m 14s", "1h 0m 5s".
    static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        if hours > 0 { return "\(hours)h \(minutes)m \(rest)s" }
        if minutes > 0 { return "\(minutes)m \(rest)s" }
        return "\(rest)s"
    }
}

enum NoticePermission: Sendable {
    case notAsked, allowed, denied
}

@MainActor
protocol NoticeCenter: AnyObject {
    func permission() async -> NoticePermission
    func askPermission() async -> Bool
    /// False when macOS refused the notification.
    func post(title: String, body: String, id: String) async -> Bool
}

/// Sends a notice, or rings the terminal's bell where notifications are off.
@MainActor
final class FinishNotifier {
    /// Nil outside an app bundle, where the system's center is unavailable.
    private let center: NoticeCenter?
    private let ringBell: () -> Void

    init(center: NoticeCenter?, ringBell: @escaping () -> Void) {
        self.center = center
        self.ringBell = ringBell
    }

    func send(_ notice: FinishNotice, folder: String, id: String) async {
        guard let center else { return ringBell() }
        var allowed = false
        switch await center.permission() {
        case .allowed: allowed = true
        case .denied: break
        case .notAsked: allowed = await center.askPermission()
        }
        if allowed, await center.post(title: notice.title, body: folder, id: id) { return }
        ringBell()
    }
}

@MainActor
final class SystemNoticeCenter: NSObject, NoticeCenter, UNUserNotificationCenterDelegate {
    private let onClick: (String) -> Void

    /// `onClick` gets the id its notice was posted with.
    init?(onClick: @escaping (String) -> Void) {
        // current() traps in a process that is not an app.
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return nil }
        self.onClick = onClick
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func permission() async -> NoticePermission { await Self.readPermission() }
    func askPermission() async -> Bool { await Self.requestPermission() }
    func post(title: String, body: String, id: String) async -> Bool {
        await Self.add(title: title, body: body, id: id)
    }

    // The system answers on its own queue, so these stay off the main actor.
    private nonisolated static func readPermission() async -> NoticePermission {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                switch settings.authorizationStatus {
                case .notDetermined: continuation.resume(returning: .notAsked)
                case .denied: continuation.resume(returning: .denied)
                default: continuation.resume(returning: .allowed)
                }
            }
        }
    }

    private nonisolated static func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    private nonisolated static func add(title: String, body: String, id: String) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        return await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: id, content: content, trigger: nil)
            ) { error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    /// Another Fantasma window may be in front, so show the banner anyway.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.identifier
        Task { @MainActor [weak self] in self?.onClick(id) }
        completionHandler()
    }
}
