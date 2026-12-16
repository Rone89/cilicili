import Foundation
import UserNotifications

nonisolated enum DailyPicksReminderSyncOutcome: Equatable, Sendable {
    case scheduled(hour: Int, minute: Int)
    case cancelled
    case permissionDenied
    case failed(String)
}

nonisolated protocol DailyPicksNotificationCenterProtocol: Sendable {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAlertAuthorization() async throws -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func removePendingRequests(withIdentifiers identifiers: [String])
}

nonisolated struct SystemDailyPicksNotificationCenter: DailyPicksNotificationCenterProtocol {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestAlertAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await UNUserNotificationCenter.current().add(request)
    }

    func removePendingRequests(withIdentifiers identifiers: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }
}

/// Pure on-device local daily reminder scheduler for Daily Picks (zero push servers).
nonisolated enum DailyPicksReminderScheduler {
    static let requestIdentifier = "cc.bili.dailyPicks.dailyReminder"
    static let routeKey = "route"
    static let routeValue = "dailyPicks"
    static let openDailyPicksNotification = Notification.Name("cc.bili.dailyPicks.openFromReminder")

    static func makeRequest(hour: Int, minute: Int) -> UNNotificationRequest {
        let clampedHour = min(max(hour, 0), 23)
        let clampedMinute = min(max(minute, 0), 59)
        let content = UNMutableNotificationContent()
        content.title = "今日必看已就绪"
        content.body = "结合你近期的观看偏好，今日视频清单已准备好了，轻点查看。"
        content.sound = .default
        content.userInfo = [routeKey: routeValue]

        var components = DateComponents()
        components.hour = clampedHour
        components.minute = clampedMinute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        return UNNotificationRequest(identifier: requestIdentifier, content: content, trigger: trigger)
    }

    static func sync(
        enabled: Bool,
        hour: Int,
        minute: Int,
        center: any DailyPicksNotificationCenterProtocol = SystemDailyPicksNotificationCenter()
    ) async -> DailyPicksReminderSyncOutcome {
        center.removePendingRequests(withIdentifiers: [requestIdentifier])
        guard enabled else { return .cancelled }

        let status = await center.authorizationStatus()
        switch status {
        case .authorized, .provisional, .ephemeral:
            break
        case .notDetermined:
            do {
                let granted = try await center.requestAlertAuthorization()
                guard granted else { return .permissionDenied }
            } catch {
                return .failed(error.localizedDescription)
            }
        case .denied:
            return .permissionDenied
        @unknown default:
            return .permissionDenied
        }

        let clampedHour = min(max(hour, 0), 23)
        let clampedMinute = min(max(minute, 0), 59)
        let request = makeRequest(hour: clampedHour, minute: clampedMinute)
        do {
            try await center.add(request)
            return .scheduled(hour: clampedHour, minute: clampedMinute)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    @MainActor static func installDelegateIfNeeded() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil {
            center.delegate = DailyPicksNotificationDelegate.shared
        }
    }
}

final class DailyPicksNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    @MainActor static let shared = DailyPicksNotificationDelegate()

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let route = response.notification.request.content.userInfo[DailyPicksReminderScheduler.routeKey] as? String
        guard route == DailyPicksReminderScheduler.routeValue else { return }
        await MainActor.run {
            NotificationCenter.default.post(name: DailyPicksReminderScheduler.openDailyPicksNotification, object: nil)
        }
    }
}
