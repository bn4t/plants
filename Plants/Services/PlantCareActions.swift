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
}

@MainActor
enum PlantCareActions {
    static func apply(
        _ outcome: CareCheckOutcome,
        to plant: Plant,
        includeFertilizer: Bool = false,
        confirmedGrowthState: GrowthState? = nil,
        photo: Data? = nil,
        adjustment: PhotoAdjustment? = nil,
        settings: AppSettingsSnapshot,
        context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) async throws -> CareActionReceipt {
        let before = CareState(plant, settings: settings)
        var events: [CareEvent] = []
        let message: String

        func log(_ kind: CareEventKind) {
            events.append(record(kind, for: plant, date: now, now: now,
                                 settings: settings, context: context, calendar: calendar))
        }

        switch outcome {
        case .dryAndWatered:
            if let adjustment, !adjustment.matches(plant, settings: settings, now: now, calendar: calendar) {
                throw CareActionError.stalePhoto
            }
            let growing = plant.growthState == .active
                || (plant.growthState == .automatic && confirmedGrowthState == .active)
            log(.watering)
            events.first?.photo = photo
            if includeFertilizer, growing,
               CareRecommendationEngine.recommendation(
                   for: plant.careInput(), hemisphere: settings.hemisphere, calendar: calendar, now: now
               ).fertilizerDue {
                log(.fertilizing)
                message = "Watering and feeding logged"
            } else {
                message = "Watering logged"
            }
            if let adjustment {
                events.first?.observation = adjustment.summary
                if let days = adjustment.checkDays {
                    plant.checkOverrideAt = now
                    plant.nextCareCheckDate = CareRecommendationEngine.reminderDate(
                        addingDays: days, to: now, hour: settings.reminderHour,
                        minute: settings.reminderMinute, calendar: calendar
                    )
                }
                if let days = adjustment.feedDays { plant.fertilizingIntervalDays = days }
            }
        case .stillDamp:
            log(.soilCheckDamp)
            message = "Still damp, check moved"
        case .remindTomorrow:
            plant.checkOverrideAt = now
            plant.nextCareCheckDate = CareRecommendationEngine.reminderDate(
                addingDays: 1, to: now, hour: settings.reminderHour,
                minute: settings.reminderMinute, calendar: calendar
            )
            message = "Check moved to tomorrow"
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
        return try await save(plant, before: before, events: [event],
                              message: kind == .fertilizing ? "Feeding logged" : "Care logged",
                              settings: settings, context: context, now: now)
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
            plant.checkOverrideAt = date
            plant.nextCareCheckDate = CareRecommendationEngine.reminderDate(
                addingDays: CareRecommendationEngine.dampRecheckDays(
                    predictedIntervalDays: prediction.predictedIntervalDays
                ),
                to: date, hour: settings.reminderHour, minute: settings.reminderMinute, calendar: calendar
            )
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
    case stalePhoto

    var errorDescription: String? {
        switch self {
        case .fertilizerRequiresMoistSoil:
            "Water first or confirm that the potting mix is already moist before feeding."
        case .stalePhoto:
            "The care plan changed. Analyze the photo again or turn off the suggested changes."
        case .newerCare:
            "This plant’s care has changed since then. Undo would overwrite a newer change."
        }
    }
}
