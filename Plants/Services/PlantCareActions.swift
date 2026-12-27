import Foundation
import SwiftData
import UIKit

fileprivate struct CareState: Equatable, Sendable {
    let feedingDays: Int
    let lastWatered: Date?
    let lastFertilized: Date?
    let nextCareCheckDate: Date?
    let checkOverrideAt: Date?
    let growthState: GrowthState
    let seasonalWatering: SeasonalWatering
    let hemisphere: Hemisphere

    init(_ plant: Plant, settings: AppSettingsSnapshot) {
        seasonalWatering = plant.seasonalWatering
        hemisphere = settings.hemisphere
        feedingDays = plant.fertilizingIntervalDays
        lastWatered = plant.lastWatered
        lastFertilized = plant.lastFertilized
        nextCareCheckDate = plant.nextCareCheckDate
        checkOverrideAt = plant.checkOverrideAt
        growthState = plant.growthState
    }
}

struct CareActionReceipt: Identifiable, Sendable {
    let id = UUID()
    let plantID: UUID
    let insertedEventIDs: [UUID]
    fileprivate let before: CareState
    fileprivate let after: CareState
    let message: String

    /// Covers a follow-up action too, so one Undo reverts both.
    func including(_ next: CareActionReceipt) -> CareActionReceipt {
        CareActionReceipt(
            plantID: plantID, insertedEventIDs: insertedEventIDs + next.insertedEventIDs,
            before: before, after: next.after, message: message
        )
    }
}

@MainActor
enum PlantCareActions {
    static func apply(
        _ outcome: CareCheckOutcome,
        to plant: Plant,
        settings: AppSettingsSnapshot,
        context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) async throws -> CareActionReceipt {
        let before = CareState(plant, settings: settings)
        var events: [CareEvent] = []
        let message: String

        switch outcome {
        case .dryAndWatered:
            events = [record(.watering, for: plant, date: now, now: now,
                             settings: settings, context: context, calendar: calendar)]
            message = "\(plant.displayName) watered. Next check \(plant.nextCheckText)."
        case .stillDamp:
            events = [record(.soilCheckDamp, for: plant, date: now, now: now,
                             settings: settings, context: context, calendar: calendar)]
            message = "\(plant.displayName) is still damp. Next check \(plant.nextCheckText)."
        case .remindTomorrow:
            plant.checkOverrideAt = now
            plant.nextCareCheckDate = CareRecommendationEngine.reminderDate(
                addingDays: 1, to: now, hour: settings.reminderHour,
                minute: settings.reminderMinute, calendar: calendar
            )
            message = "You’ll be reminded about \(plant.displayName) tomorrow."
        }

        return try await save(plant, before: before, events: events, message: message,
                              settings: settings, context: context, now: now)
    }

    static func logCare(
        kind: CareEventKind,
        for plant: Plant,
        date: Date,
        soilWasMoist: Bool,
        settings: AppSettingsSnapshot,
        context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) async throws -> CareActionReceipt {
        if kind == .fertilizing && !soilWasMoist {
            throw CareActionError.fertilizerRequiresMoistSoil
        }

        let before = CareState(plant, settings: settings)
        let event = record(kind, for: plant, date: date, now: now,
                           settings: settings, context: context, calendar: calendar)
        let day = date.formatted(.dateTime.month(.abbreviated).day())
        return try await save(plant, before: before, events: [event],
                              message: "\(kind == .fertilizing ? "Feeding" : "Watering") logged for \(day).",
                              settings: settings, context: context, now: now)
    }

    /// Keeps what ChatGPT saw with the watering and applies its changes to the care plan.
    /// The changes are dropped when the plan moved on while the photo was being checked.
    static func apply(
        _ review: PhotoAdjustment,
        to plant: Plant,
        event: CareEvent,
        settings: AppSettingsSnapshot,
        context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) async throws -> CareActionReceipt {
        let before = CareState(plant, settings: settings)
        event.observation = review.note
        if review.matches(plant, settings: settings, now: now, calendar: calendar) {
            if let days = review.checkDays {
                plant.checkOverrideAt = now
                plant.nextCareCheckDate = CareRecommendationEngine.reminderDate(
                    addingDays: days, to: now, hour: settings.reminderHour,
                    minute: settings.reminderMinute, calendar: calendar
                )
            }
            if let days = review.feedDays { plant.fertilizingIntervalDays = days }
        }
        return try await save(plant, before: before, events: [], message: review.finding,
                              settings: settings, context: context, now: now)
    }

    /// Puts back the plan from before a photo review and keeps the photo and its note.
    static func keepPreviousPlan(
        from review: CareActionReceipt,
        for plant: Plant,
        settings: AppSettingsSnapshot,
        context: ModelContext
    ) async throws -> CareActionReceipt {
        let before = CareState(plant, settings: settings)
        plant.nextCareCheckDate = review.before.nextCareCheckDate
        plant.checkOverrideAt = review.before.checkOverrideAt
        plant.fertilizingIntervalDays = review.before.feedingDays
        return try await save(plant, before: before, events: [], message: "Your old plan is back.",
                              settings: settings, context: context, now: .now)
    }

    /// Removes a history entry and rebuilds the dates that came from it.
    static func delete(
        _ event: CareEvent,
        from plant: Plant,
        settings: AppSettingsSnapshot,
        context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) async throws {
        let kind = CareEventKind(rawValue: event.kind)
        let date = event.date
        plant.events.removeAll { $0.id == event.id }
        context.delete(event)
        func latest(_ kind: CareEventKind) -> Date? {
            plant.events.filter { $0.kind == kind.rawValue }.map(\.date).max()
        }

        switch kind {
        case .watering where date == plant.lastWatered:
            plant.lastWatered = latest(.watering)
            plant.checkOverrideAt = nil
            plant.nextCareCheckDate = nil
        case .soilCheckDamp where date == plant.checkOverrideAt:
            plant.checkOverrideAt = nil
            plant.nextCareCheckDate = nil
        case .fertilizing where date == plant.lastFertilized:
            plant.lastFertilized = latest(.fertilizing)
        default: break
        }
        plant.updateEstimatedCheck(settings: settings, calendar: calendar, now: now)
        try context.saveCareChanges()
        await NotificationService.shared.scheduleSoilCheck(for: plant, settings: settings, now: now)
    }

    static func delete(_ plant: Plant, context: ModelContext) throws {
        let id = plant.id
        context.delete(plant)
        try context.saveCareChanges()
        NotificationService.shared.cancel(for: id)
    }

    private static func record(
        _ kind: CareEventKind,
        for plant: Plant,
        date: Date,
        now: Date,
        settings: AppSettingsSnapshot,
        context: ModelContext,
        calendar: Calendar
    ) -> CareEvent {
        // Include the just-completed cycle in the estimate. Older entries only fill in history.
        let event = CareEvent(kind: kind, date: date, plant: plant)
        context.insert(event)
        switch kind {
        case .watering:
            guard date > (plant.lastWatered ?? .distantPast) else { break }
            plant.lastWatered = date
            if date >= (plant.checkOverrideAt ?? .distantPast) {
                plant.checkOverrideAt = nil
                plant.updateEstimatedCheck(settings: settings, calendar: calendar, now: now)
            }
        case .fertilizing:
            if date > (plant.lastFertilized ?? .distantPast) {
                plant.lastFertilized = date
            }
        case .soilCheckDamp:
            guard date >= (plant.lastWatered ?? .distantPast),
                  date >= (plant.checkOverrideAt ?? .distantPast) else { break }
            let prediction = CareRecommendationEngine.recommendation(
                for: plant.careInput(), hemisphere: settings.hemisphere, calendar: calendar, now: date
            )
            let recheck = CareRecommendationEngine.reminderDate(
                addingDays: CareRecommendationEngine.dampRecheckDays(
                    predictedIntervalDays: prediction.predictedIntervalDays
                ),
                to: date, hour: settings.reminderHour, minute: settings.reminderMinute, calendar: calendar
            )
            // Finding damp soil early is no reason to check sooner than planned.
            guard recheck > (plant.nextCareCheckDate ?? .distantPast) else { break }
            plant.checkOverrideAt = date
            plant.nextCareCheckDate = recheck
        }
        return event
    }

    private static func save(
        _ plant: Plant,
        before: CareState,
        events: [CareEvent],
        message: String,
        settings: AppSettingsSnapshot,
        context: ModelContext,
        now: Date
    ) async throws -> CareActionReceipt {
        try context.saveCareChanges()
        let receipt = CareActionReceipt(
            plantID: plant.id, insertedEventIDs: events.map(\.id),
            before: before, after: CareState(plant, settings: settings), message: message
        )
        await NotificationService.shared.scheduleSoilCheck(for: plant, settings: settings, now: now)
        if settings.hapticsEnabled {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        return receipt
    }

    static func undo(
        _ receipt: CareActionReceipt,
        plant: Plant,
        settings: AppSettingsSnapshot,
        context: ModelContext
    ) async throws {
        guard plant.id == receipt.plantID else { return }
        guard CareState(plant, settings: settings) == receipt.after else { throw CareActionError.newerCare }
        for event in plant.events where receipt.insertedEventIDs.contains(event.id) {
            context.delete(event)
        }
        plant.fertilizingIntervalDays = receipt.before.feedingDays
        plant.lastWatered = receipt.before.lastWatered
        plant.lastFertilized = receipt.before.lastFertilized
        plant.nextCareCheckDate = receipt.before.nextCareCheckDate
        plant.checkOverrideAt = receipt.before.checkOverrideAt
        plant.growthState = receipt.before.growthState
        try context.saveCareChanges()
        await NotificationService.shared.scheduleSoilCheck(for: plant, settings: settings)
    }
}

extension ModelContext {
    func plant(_ id: UUID) -> Plant? {
        try? fetch(FetchDescriptor<Plant>(predicate: #Predicate { $0.id == id })).first
    }

    func saveCareChanges() throws {
        do {
            try save()
        } catch {
            rollback()
            throw error
        }
    }
}

enum CareActionError: LocalizedError {
    case fertilizerRequiresMoistSoil
    case newerCare

    var errorDescription: String? {
        switch self {
        case .fertilizerRequiresMoistSoil:
            "Water first or confirm that the potting mix is already moist before feeding."
        case .newerCare:
            "This plant’s care has changed since then. Undo would overwrite a newer change."
        }
    }
}
