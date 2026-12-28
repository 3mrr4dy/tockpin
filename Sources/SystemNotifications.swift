import Foundation
import UserNotifications

@MainActor protocol NotificationService {
    func statusLabel() async -> String
    func authorize() async throws
    func deliver(id: UUID, title: String, kind: Kind, sound: AlertSoundChoice, interactive: Bool) async throws
    func remove(_ id: UUID)
}

@MainActor
final class SystemNotifications: NSObject, NotificationService, UNUserNotificationCenterDelegate {
    private static let categoryID = "tockpin.timer"
    private static let completeID = "tockpin.complete"
    private static let snoozePrefix = "tockpin.snooze."
    private static let snoozeMinutes = [1, 5, 7, 10, 15, 30]
    private let center = UNUserNotificationCenter.current()
    var onAction: ((UUID, Action) -> Void)?

    enum Action: Sendable {
        case open, complete, snooze(Int)
    }
    enum DeliveryError: LocalizedError {
        case permission, alertsDisabled
        var errorDescription: String? {
            switch self {
            case .permission: "Allow notifications in System Settings to get alerts as banners."
            case .alertsDisabled: "Banners are off for Tockpin. Enable them in System Settings → Notifications."
            }
        }
    }

    func register() {
        center.delegate = self
        let complete = UNNotificationAction(identifier: Self.completeID, title: "Close", options: [])
        let snooze = UNNotificationAction(identifier: Self.snoozePrefix + "5", title: "Snooze 5 minutes", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.categoryID, actions: [complete, snooze],
                                   intentIdentifiers: [], options: [])
        ])
    }

    func statusLabel() async -> String {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return "Not Requested"
        case .authorized, .provisional: return settings.alertSetting == .enabled ? "Permission Granted" : "Banners Off"
        default: return "Permission Denied"
        }
    }
    func authorize() async throws {
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw DeliveryError.permission
        }
        try await checkDeliverySettings()
    }

    private func checkDeliverySettings() async throws {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            throw DeliveryError.permission
        }
        guard settings.alertSetting == .enabled else { throw DeliveryError.alertsDisabled }
    }

    func deliver(id: UUID, title: String, kind: Kind, sound: AlertSoundChoice, interactive: Bool) async throws {
        try await checkDeliverySettings()
        try Task.checkCancellation()
        let content = UNMutableNotificationContent()
        content.title = kind.rawValue
        content.body = title
        if interactive { content.categoryIdentifier = Self.categoryID }
        if let resource = sound.systemResourceName {
            let name = (resource as NSString).deletingPathExtension
            content.sound = Bundle.main.url(forResource: name, withExtension: "wav") != nil
                ? UNNotificationSound(named: UNNotificationSoundName(rawValue: resource))
                : .default
        }
        let request = UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil)
        try await center.add(request)
    }

    func remove(_ id: UUID) {
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard let id = UUID(uuidString: response.notification.request.identifier) else { return }
        let identifier = response.actionIdentifier
        await handle(id, identifier: identifier)
    }

    private func handle(_ id: UUID, identifier: String) {
        switch identifier {
        case UNNotificationDefaultActionIdentifier: onAction?(id, .open)
        case Self.completeID: onAction?(id, .complete)
        default:
            guard identifier.hasPrefix(Self.snoozePrefix),
                  let minutes = Int(identifier.dropFirst(Self.snoozePrefix.count)),
                  Self.snoozeMinutes.contains(minutes) else { return }
            onAction?(id, .snooze(minutes))
        }
    }
}
