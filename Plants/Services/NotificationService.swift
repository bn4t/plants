import Foundation
import SwiftData
import UIKit
import UserNotifications

/// UIKit aborts the app unless a notification tap finishes on the main thread, so
/// the delegate callbacks must stay on the main actor.
@MainActor
final class NotificationService: NSObject, @preconcurrency UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    static let soilCheckCategory = "SOIL_CHECK_REMINDER"
    static let dryAndWateredAction = "DRY_AND_WATERED"
    static let stillDampAction = "STILL_DAMP"
    static let remindTomorrowAction = "REMIND_TOMORROW"

    private var modelContainer: ModelContainer?

    func configureAtLaunch(modelContainer: ModelContainer?) {
        if let modelContainer {
            self.modelContainer = modelContainer
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let dry = UNNotificationAction(
            identifier: Self.dryAndWateredAction,
            title: CareCheckOutcome.dryAndWatered.title,
            options: [.foreground]
        )
        let damp = UNNotificationAction(
            identifier: Self.stillDampAction,
            title: CareCheckOutcome.stillDamp.title,
            options: [.foreground]
        )
        let tomorrow = UNNotificationAction(
            identifier: Self.remindTomorrowAction,
            title: CareCheckOutcome.remindTomorrow.title,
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
    func scheduleSoilCheck(
        for plant: Plant,
        settings: AppSettingsSnapshot,
        now: Date = .now
    ) async -> Bool {
        let id = Self.notificationIdentifier(for: plant.id)
        let center = UNUserNotificationCenter.current()
        guard let dueDate = plant.nextCareCheckDate else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return true
        }
        let components = Self.reminderComponents(for: dueDate, settings: settings, now: now)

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
        let rule = plant.soilCheckGuidance
        return rule + (rule.hasSuffix(".") ? "" : ".") + " Feeding is due too if you see new growth."
    }

    /// A check that is already due reminds again at the next reminder time instead of going silent.
    nonisolated static func reminderComponents(
        for dueDate: Date,
        settings: AppSettingsSnapshot,
        now: Date,
        calendar: Calendar = .current
    ) -> DateComponents {
        func reminder(_ days: Int, after date: Date) -> Date {
            CareRecommendationEngine.reminderDate(
                addingDays: days, to: date, hour: settings.reminderHour,
                minute: settings.reminderMinute, calendar: calendar
            )
        }
        let upcoming = [reminder(0, after: dueDate), reminder(0, after: now)].first { $0 > now }
        return calendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: upcoming ?? reminder(1, after: now)
        )
    }

    @discardableResult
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
            open(plantID)
        case UNNotificationDismissActionIdentifier:
            break
        default:
            break
        }
    }

    /// Starts with the tapped plant, then offers the others that are due.
    private func open(_ plantID: UUID) {
        let due = duePlantIDs()
        if due.contains(plantID) {
            AppRouter.shared.openFromReminder(
                CareCheckSession(plantIDs: [plantID] + due.filter { $0 != plantID })
            )
        } else {
            AppRouter.shared.openPlantFromReminder(plantID)
        }
    }

    private func apply(_ outcome: CareCheckOutcome, to plantID: UUID) async {
        guard let context = modelContainer?.mainContext, let plant = context.plant(plantID) else { return }
        guard duePlantIDs().contains(plantID) else { return open(plantID) }
        let settings = AppSettings().snapshot
        guard let receipt = try? await PlantCareActions.apply(
            outcome, to: plant, settings: settings, context: context
        ) else { return open(plantID) }

        if outcome == .dryAndWatered {
            AppRouter.shared.openFromReminder(CareCheckSession(
                plantIDs: [plantID] + duePlantIDs(),
                watering: WateringSession(plant: plant, receipt: receipt, settings: settings)
            ))
        } else {
            AppRouter.shared.show(receipt.message) {
                try await PlantCareActions.undo(receipt, plant: plant, settings: settings, context: context)
            }
        }
    }

    private func duePlantIDs() -> [UUID] {
        let settings = AppSettings()
        let plants = (try? modelContainer?.mainContext.fetch(FetchDescriptor<Plant>())) ?? []
        return settings.duePlants(in: plants).map(\.id)
    }

    nonisolated static func notificationIdentifier(for plantID: UUID) -> String {
        "\(plantID.uuidString)-soil-check"
    }
}
