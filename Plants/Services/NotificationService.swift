import Foundation
import SwiftData
import UIKit
import UserNotifications

final class NotificationService: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationService()

    static let soilCheckCategory = "SOIL_CHECK_REMINDER"
    static let dryAndWateredAction = "DRY_AND_WATERED"
    static let stillDampAction = "STILL_DAMP"
    static let remindTomorrowAction = "REMIND_TOMORROW"

    private var modelContainer: ModelContainer?

    /// Plant tapped open from a notification before the UI subscribed to
    /// `plantNotificationOpened`; consumed by the shell once it appears.
    @MainActor private(set) var pendingOpenedPlantID: UUID?
    @MainActor private var pendingReceipt: CareActionReceipt?

    @MainActor
    func consumePendingReceipt() -> CareActionReceipt? {
        defer { pendingReceipt = nil }
        return pendingReceipt
    }

    @MainActor
    func consumePendingOpenedPlantID() -> UUID? {
        defer { pendingOpenedPlantID = nil }
        return pendingOpenedPlantID
    }

    @MainActor
    func configureAtLaunch(modelContainer: ModelContainer?) {
        if let modelContainer {
            self.modelContainer = modelContainer
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let dry = UNNotificationAction(
            identifier: Self.dryAndWateredAction,
            title: "Dry, watered",
            options: [.foreground]
        )
        let damp = UNNotificationAction(
            identifier: Self.stillDampAction,
            title: "Still damp",
            options: [.foreground]
        )
        let tomorrow = UNNotificationAction(
            identifier: Self.remindTomorrowAction,
            title: "Remind tomorrow",
            options: [.foreground]
        )
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.soilCheckCategory,
                actions: [dry, damp, tomorrow],
                intentIdentifiers: [],
                options: []
            )
        ])
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestPermission() async -> Bool {
        let status = await authorizationStatus()
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            return (try? await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .sound, .badge]
            )) ?? false
        @unknown default:
            return false
        }
    }

    @discardableResult
    @MainActor
    func scheduleSoilCheck(
        for plant: Plant,
        settings: AppSettingsSnapshot,
        now: Date = .now
    ) async -> Bool {
        let id = Self.notificationIdentifier(for: plant.id)
        let center = UNUserNotificationCenter.current()
        guard let dueDate = plant.nextCareCheckDate,
              let components = Self.reminderComponents(for: dueDate, settings: settings, now: now) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return true
        }

        let name = plant.commonName.isEmpty ? "your plant" : plant.commonName
        let content = UNMutableNotificationContent()
        content.title = "Check \(name)'s soil"
        content.body = Self.reminderBody(for: plant, settings: settings, on: dueDate)
        content.sound = .default
        content.categoryIdentifier = Self.soilCheckCategory
        content.interruptionLevel = .active
        content.userInfo = ["plantId": plant.id.uuidString]

        // Adding the same identifier replaces a pending request without a cancellation gap.
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            center.removeDeliveredNotifications(withIdentifiers: [id])
            return true
        } catch {
            return false
        }
    }

    static func reminderBody(for plant: Plant, settings: AppSettingsSnapshot, on date: Date) -> String {
        let plan = CareRecommendationEngine.recommendation(
            for: plant.careInput(), hemisphere: settings.hemisphere, now: date
        )
        guard plan.fertilizerDue else { return plant.soilCheckGuidance }
        return "Check for new growth before feeding. Open Plants to log it with watering. " + plant.soilCheckGuidance
    }

    static func reminderComponents(
        for dueDate: Date,
        settings: AppSettingsSnapshot,
        now: Date,
        calendar: Calendar = .current
    ) -> DateComponents? {
        let reminder = CareRecommendationEngine.reminderDate(
            addingDays: 0, to: dueDate, hour: settings.reminderHour,
            minute: settings.reminderMinute, calendar: calendar
        )
        guard reminder > now else { return nil }
        return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder)
    }

    @discardableResult
    @MainActor
    func rescheduleAll(
        for plants: [Plant],
        settings: AppSettingsSnapshot,
        now: Date = .now
    ) async -> Bool {
        var succeeded = true
        for plant in plants {
            guard !Task.isCancelled else { return false }
            if plant.modelContext != nil && !plant.isDeleted {
                if !(await scheduleSoilCheck(for: plant, settings: settings, now: now)) {
                    succeeded = false
                }
            }
        }
        return succeeded
    }

    func cancel(for plantID: UUID) {
        let ids = [Self.notificationIdentifier(for: plantID)]
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }

    func cancelAllNotifications() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    func scheduleTestNotification() async throws {
        let content = UNMutableNotificationContent()
        content.title = "Check your plant's soil"
        content.body = "Water only if the potting mix has reached the recommended dryness."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "test-\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        )
        try await UNUserNotificationCenter.current().add(request)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let idString = userInfo["plantId"] as? String,
              let plantID = UUID(uuidString: idString)
        else {
            return
        }

        switch response.actionIdentifier {
        case Self.dryAndWateredAction:
            await apply(.dryAndWatered, to: plantID)
        case Self.stillDampAction:
            await apply(.stillDamp, to: plantID)
        case Self.remindTomorrowAction:
            await apply(.remindTomorrow, to: plantID)
        case UNNotificationDefaultActionIdentifier:
            await MainActor.run {
                // A cold-start tap can land before the shell subscribes —
                // buffer the target so it is applied once the UI is ready.
                pendingOpenedPlantID = plantID
                NotificationCenter.default.post(
                    name: .plantNotificationOpened,
                    object: nil,
                    userInfo: ["plantId": plantID]
                )
            }
        case UNNotificationDismissActionIdentifier:
            break
        default:
            break
        }
    }

    @MainActor
    private func apply(_ outcome: CareCheckOutcome, to plantID: UUID) async {
        guard let modelContainer else { return }
        let context = modelContainer.mainContext
        let descriptor = FetchDescriptor<Plant>(predicate: #Predicate<Plant> { $0.id == plantID })
        guard let plant = try? context.fetch(descriptor).first else { return }
        let settings = AppSettings().snapshot
        guard CareRecommendationEngine.recommendation(
            for: plant.careInput(), hemisphere: settings.hemisphere
        ).status.isDue else { return }
        guard let receipt = try? await PlantCareActions.apply(
            outcome,
            to: plant,
            settings: settings,
            context: context
        ) else { return }
        pendingReceipt = receipt
        NotificationCenter.default.post(name: .plantCareActionCompleted, object: nil)
    }

    static func notificationIdentifier(for plantID: UUID) -> String {
        "\(plantID.uuidString)-soil-check"
    }
}

extension Notification.Name {
    static let plantNotificationOpened = Notification.Name("plantNotificationOpened")
    static let plantCareActionCompleted = Notification.Name("plantCareActionCompleted")
}
