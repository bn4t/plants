import SwiftData
import XCTest
@testable import Plants

@MainActor
final class PlantCareActionsTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar
    }()

    private var settings: AppSettingsSnapshot {
        AppSettingsSnapshot(
            hemisphere: .northern,
            reminderHour: 9,
            reminderMinute: 0,
            hapticsEnabled: false
        )
    }

    func testWateringImmediatelySchedulesWithTheCycleItCompletes() async throws {
        let (_, context, plant) = try makeStore()
        for day in [1, 5, 11, 19] {
            _ = try await PlantCareActions.apply(
                .dryAndWatered, to: plant, settings: settings, context: context,
                now: date(2026, 8, day), calendar: calendar
            )
            if day == 11 {
                // Two completed cycles (4 and 6 days) replace the 10-day baseline.
                XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 16, 9))
            }
        }
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 25, 9))
    }

    func testBackfilledWateringPreservesMoreRecentDampOrSnoozedCheck() async throws {
        for outcome in [CareCheckOutcome.stillDamp, .remindTomorrow] {
            let (_, context, plant) = try makeStore()
            _ = try await PlantCareActions.apply(
                outcome, to: plant, settings: settings, context: context,
                now: date(2026, 8, 20), calendar: calendar
            )
            let recheck = plant.nextCareCheckDate
            let watering = date(2026, 8, 17)
            _ = try await PlantCareActions.logCare(
                kind: .watering, for: plant, date: watering, soilWasMoist: false,
                settings: settings, context: context, calendar: calendar
            )
            XCTAssertEqual(plant.lastWatered, watering)
            XCTAssertEqual(plant.nextCareCheckDate, recheck)
        }
    }

    func testBackdatedWateringUsesCurrentSeasonLikeAddPlant() async throws {
        let (_, context, plant) = try makeStore()
        plant.wateringIntervalSpring = 12
        plant.wateringIntervalSummer = 5
        _ = try await PlantCareActions.logCare(
            kind: .watering, for: plant, date: date(2026, 5, 30), soilWasMoist: false,
            settings: settings, context: context, now: date(2026, 6, 1), calendar: calendar
        )
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 6, 4, 9))
    }

    func testChangingHemisphereRecalculatesEstimateButPreservesCoincidentSnoozeAfterUndo() async throws {
        let (_, context, plant) = try makeStore()
        let south = AppSettingsSnapshot(
            hemisphere: .southern, reminderHour: 16, reminderMinute: 0, hapticsEnabled: false
        )
        let now = date(2026, 8, 10)
        plant.lastWatered = date(2026, 8, 1)
        plant.wateringIntervalWinter = 20
        plant.updateEstimatedCheck(settings: settings, calendar: calendar, now: now)
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 11, 9))
        plant.updateEstimatedCheck(settings: south, calendar: calendar, now: now)
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 21, 16))
        plant.updateEstimatedCheck(settings: settings, calendar: calendar, now: now)
        _ = try await PlantCareActions.apply(
            .remindTomorrow, to: plant, settings: settings, context: context, now: now, calendar: calendar
        )
        let receipt = try await PlantCareActions.apply(
            .dryAndWatered, to: plant, settings: settings, context: context,
            now: date(2026, 8, 10, 18), calendar: calendar
        )
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 20, 9))
        try await PlantCareActions.undo(receipt, plant: plant, settings: settings, context: context)
        plant.updateEstimatedCheck(settings: south, calendar: calendar, now: now)
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 11, 9))
    }

    func testStaleUndoCannotEraseNewerCare() async throws {
        let (_, context, plant) = try makeStore()
        let first = try await PlantCareActions.apply(
            .stillDamp, to: plant, settings: settings, context: context,
            now: date(2026, 8, 1), calendar: calendar
        )
        _ = try await PlantCareActions.apply(
            .dryAndWatered, to: plant, settings: settings, context: context,
            now: date(2026, 8, 3), calendar: calendar
        )
        do {
            try await PlantCareActions.undo(first, plant: plant, settings: settings, context: context)
            XCTFail("Expected stale undo to be rejected")
        } catch CareActionError.newerCare {
            XCTAssertEqual(plant.lastWatered, date(2026, 8, 3))
            XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 13, 9))
            XCTAssertEqual(plant.events.count, 2)
        }
    }

    func testUndoSnoozeCannotRestoreEstimateFromBeforePlanEdit() async throws {
        let (_, context, plant) = try makeStore()
        let now = date(2026, 8, 10)
        plant.lastWatered = date(2026, 8, 1)
        plant.updateEstimatedCheck(settings: settings, calendar: calendar, now: now)
        let receipt = try await PlantCareActions.apply(
            .remindTomorrow, to: plant, settings: settings, context: context, now: now, calendar: calendar
        )
        plant.wateringIntervalSummer = 15
        plant.updateEstimatedCheck(settings: settings, calendar: calendar, now: now)
        try context.save()

        do {
            try await PlantCareActions.undo(receipt, plant: plant, settings: settings, context: context)
            XCTFail("Undo would restore the old ten-day estimate")
        } catch CareActionError.newerCare {
            XCTAssertEqual(plant.checkOverrideAt, now)
            XCTAssertEqual(plant.wateringIntervalSummer, 15)
        }
    }

    func testSnoozingDoesNotChangeGrowthOrEnableAutomaticFeeding() async throws {
        let (_, context, plant) = try makeStore()
        _ = try await PlantCareActions.apply(
            .remindTomorrow, to: plant,
            settings: settings, context: context, now: date(2026, 8, 1), calendar: calendar
        )
        XCTAssertEqual(plant.growthState, .automatic)
        _ = try await PlantCareActions.apply(
            .dryAndWatered, to: plant,
            settings: settings, context: context, now: date(2026, 8, 2), calendar: calendar
        )
        XCTAssertNil(plant.lastFertilized)
    }

    func testManualDampCheckUsesObservationDateAndCannotReplaceLaterWatering() async throws {
        let (_, context, plant) = try makeStore()
        _ = try await PlantCareActions.logCare(
            kind: .soilCheckDamp, for: plant, date: date(2026, 8, 20), soilWasMoist: true,
            settings: settings, context: context, calendar: calendar
        )
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 22, 9))
        _ = try await PlantCareActions.apply(
            .dryAndWatered, to: plant, settings: settings, context: context,
            now: date(2026, 8, 21), calendar: calendar
        )
        _ = try await PlantCareActions.logCare(
            kind: .soilCheckDamp, for: plant, date: date(2026, 8, 15), soilWasMoist: true,
            settings: settings, context: context, calendar: calendar
        )
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 31, 9))
    }

    func testStillDampRecordsObservationAndReschedules() async throws {
        let (container, context, plant) = try makeStore()
        _ = container
        let now = date(2026, 8, 23, 14)
        plant.nextCareCheckDate = now

        _ = try await PlantCareActions.apply(
            .stillDamp,
            to: plant,
            settings: settings,
            context: context,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(plant.events.count, 1)
        XCTAssertEqual(plant.events.first?.kind, CareEventKind.soilCheckDamp.rawValue)
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 25, 9))
    }

    func testTomorrowDoesNotTrainCareModel() async throws {
        let (container, context, plant) = try makeStore()
        _ = container
        let now = date(2026, 8, 23, 14)

        _ = try await PlantCareActions.apply(
            .remindTomorrow,
            to: plant,
            settings: settings,
            context: context,
            now: now,
            calendar: calendar
        )

        XCTAssertTrue(plant.events.isEmpty)
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 24, 9))
    }

    func testFeedingAfterWateringSharesOneUndo() async throws {
        let (_, context, plant) = try makeStore()
        let now = date(2026, 8, 23, 14)
        let watering = try await PlantCareActions.apply(
            .dryAndWatered, to: plant, settings: settings, context: context, now: now, calendar: calendar
        )
        let feeding = try await PlantCareActions.logCare(
            kind: .fertilizing, for: plant, date: now, soilWasMoist: true,
            settings: settings, context: context, now: now, calendar: calendar
        )
        XCTAssertEqual(plant.lastFertilized, now)
        XCTAssertEqual(plant.growthState, .automatic)

        try await PlantCareActions.undo(
            watering.including(feeding), plant: plant, settings: settings, context: context
        )
        XCTAssertNil(plant.lastWatered)
        XCTAssertNil(plant.lastFertilized)
        XCTAssertTrue(try context.fetch(FetchDescriptor<CareEvent>()).isEmpty)
    }

    func testDampSoilFoundEarlyKeepsThePlannedCheck() async throws {
        let (_, context, plant) = try makeStore()
        plant.nextCareCheckDate = date(2026, 8, 29, 9)
        _ = try await PlantCareActions.apply(
            .stillDamp, to: plant, settings: settings, context: context,
            now: date(2026, 8, 23), calendar: calendar
        )
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 29, 9))
        XCTAssertEqual(plant.events.map(\.kind), [CareEventKind.soilCheckDamp.rawValue])
    }

    func testDeletingTheLatestWateringReturnsToTheOneBefore() async throws {
        let (_, context, plant) = try makeStore()
        for day in [1, 8] {
            _ = try await PlantCareActions.apply(
                .dryAndWatered, to: plant, settings: settings, context: context,
                now: date(2026, 8, day), calendar: calendar
            )
        }
        let latest = try XCTUnwrap(plant.events.first { $0.date == date(2026, 8, 8) })
        try await PlantCareActions.delete(
            latest, from: plant, settings: settings, context: context, now: date(2026, 8, 9), calendar: calendar
        )
        XCTAssertEqual(plant.lastWatered, date(2026, 8, 1))
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 11, 9))

        let only = try XCTUnwrap(plant.events.first)
        try await PlantCareActions.delete(
            only, from: plant, settings: settings, context: context, now: date(2026, 8, 9), calendar: calendar
        )
        XCTAssertNil(plant.lastWatered)
        XCTAssertEqual(plant.nextCareCheckDate, date(2026, 8, 9, 9))
        XCTAssertTrue(try context.fetch(FetchDescriptor<CareEvent>()).isEmpty)
    }

    func testUndoRestoresDatesAndRemovesInsertedEvents() async throws {
        let (container, context, plant) = try makeStore()
        _ = container
        let previousWatering = date(2026, 8, 12)
        let previousCheck = date(2026, 8, 22, 9)
        plant.lastWatered = previousWatering
        plant.nextCareCheckDate = previousCheck
        try context.save()

        let receipt = try await PlantCareActions.apply(
            .dryAndWatered,
            to: plant,
            settings: settings,
            context: context,
            now: date(2026, 8, 23, 14),
            calendar: calendar
        )
        try await PlantCareActions.undo(
            receipt,
            plant: plant,
            settings: settings,
            context: context
        )

        XCTAssertEqual(plant.lastWatered, previousWatering)
        XCTAssertEqual(plant.nextCareCheckDate, previousCheck)
        let events = try context.fetch(FetchDescriptor<CareEvent>())
        XCTAssertTrue(events.isEmpty)
    }

    func testBackfilledWateringDoesNotRegressSchedule() async throws {
        let (container, context, plant) = try makeStore()
        _ = container
        let recent = date(2026, 8, 21)
        let dueCheck = date(2026, 8, 31, 9)
        plant.lastWatered = recent
        plant.nextCareCheckDate = dueCheck
        try context.save()

        _ = try await PlantCareActions.logCare(
            kind: .watering,
            for: plant,
            date: date(2026, 8, 10),
            soilWasMoist: false,
            settings: settings,
            context: context
        )

        XCTAssertEqual(plant.lastWatered, recent)
        XCTAssertEqual(plant.nextCareCheckDate, dueCheck)
        XCTAssertEqual(plant.events.map(\.kind), [CareEventKind.watering.rawValue])
    }

    func testBackfilledFertilizingDoesNotRegressLastFertilized() async throws {
        let (container, context, plant) = try makeStore()
        _ = container
        let recent = date(2026, 8, 21)
        plant.lastFertilized = recent
        try context.save()

        _ = try await PlantCareActions.logCare(
            kind: .fertilizing,
            for: plant,
            date: date(2026, 8, 10),
            soilWasMoist: true,
            settings: settings,
            context: context
        )

        XCTAssertEqual(plant.lastFertilized, recent)
        XCTAssertEqual(plant.events.map(\.kind), [CareEventKind.fertilizing.rawValue])
    }

    func testManualFertilizerRejectsDryMedia() async throws {
        let (container, context, plant) = try makeStore()
        _ = container
        do {
            _ = try await PlantCareActions.logCare(
                kind: .fertilizing,
                for: plant,
                date: Date.now,
                soilWasMoist: false,
                settings: settings,
                context: context
            )
            XCTFail("Expected dry-media protection")
        } catch CareActionError.fertilizerRequiresMoistSoil {
            XCTAssertNil(plant.lastFertilized)
        }
    }

    func testWinterPromptsForGrowthWithoutAssumingItOrSkippingRest() async throws {
        let (_, context, plant) = try makeStore()
        let now = date(2026, 12, 26)
        let plan = CareRecommendationEngine.recommendation(
            for: plant.careInput(), hemisphere: .northern, calendar: calendar, now: now
        )
        XCTAssertFalse(plan.fertilizerActive)
        XCTAssertTrue(plan.fertilizerDue)
        XCTAssertTrue(NotificationService.reminderBody(for: plant, settings: settings, on: now).contains("growth"))
        _ = try await PlantCareActions.apply(
            .dryAndWatered, to: plant, settings: settings, context: context,
            now: now, calendar: calendar
        )
        XCTAssertNil(plant.lastFertilized)
        plant.growthState = .resting
        XCTAssertEqual(NotificationService.reminderBody(for: plant, settings: settings, on: now), plant.soilCheckGuidance)
        plant.growthState = .automatic
        plant.fertilizingIntervalDays = 0
        XCTAssertEqual(NotificationService.reminderBody(for: plant, settings: settings, on: now), plant.soilCheckGuidance)
    }

    func testProjectedFeedingCheckAtReminderTime() throws {
        let (_, _, plant) = try makeStore()
        plant.lastFertilized = date(2026, 12, 1)
        XCTAssertFalse(NotificationService.reminderBody(for: plant, settings: settings, on: date(2026, 12, 29)).contains("growth"))
        XCTAssertTrue(NotificationService.reminderBody(for: plant, settings: settings, on: date(2027, 1, 2)).contains("growth"))
    }

    func testPhotoReviewStartsFromTheCycleJustLogged() async throws {
        let (_, context, plant) = try makeStore()
        for day in [1, 5, 11] {
            _ = try await PlantCareActions.apply(
                .dryAndWatered, to: plant, settings: settings, context: context,
                now: date(2026, 8, day), calendar: calendar
            )
        }
        let snapshot = PhotoContext(plant, settings: settings, now: date(2026, 8, 11), calendar: calendar)
        XCTAssertEqual(snapshot.checkDays, 5)
    }

    func testPhotoReviewUpdatesThePlanAndUndoesWithTheWatering() async throws {
        let (_, context, plant) = try makeStore()
        let now = date(2026, 12, 26)
        let watering = try await PlantCareActions.apply(
            .dryAndWatered, to: plant, settings: settings, context: context, now: now, calendar: calendar
        )
        let event = try XCTUnwrap(plant.events.first)
        event.photo = Data([1, 2, 3])
        let review = try await PlantCareActions.apply(
            assessment(plant, checkDays: 8, feedDays: 40, now: now), to: plant, event: event,
            settings: settings, context: context, now: now, calendar: calendar
        )
        XCTAssertEqual(plant.nextCareCheckDate, date(2027, 1, 3, 9))
        XCTAssertEqual(plant.fertilizingIntervalDays, 40)
        XCTAssertNil(plant.lastFertilized)
        XCTAssertEqual(event.observation, "Drooping leaves. Move it out of direct sun.")

        try await PlantCareActions.undo(
            watering.including(review), plant: plant, settings: settings, context: context
        )
        XCTAssertEqual(plant.fertilizingIntervalDays, 30)
        XCTAssertNil(plant.nextCareCheckDate)
        XCTAssertTrue(plant.events.isEmpty)
    }

    func testKeepingTheOldPlanLeavesThePhotoAndFeedingLogged() async throws {
        let (_, context, plant) = try makeStore()
        let now = date(2026, 12, 26)
        _ = try await PlantCareActions.apply(
            .dryAndWatered, to: plant, settings: settings, context: context, now: now, calendar: calendar
        )
        let event = try XCTUnwrap(plant.events.first)
        let review = try await PlantCareActions.apply(
            assessment(plant, checkDays: 12, feedDays: 40, now: now), to: plant, event: event,
            settings: settings, context: context, now: now, calendar: calendar
        )
        XCTAssertEqual(plant.nextCareCheckDate, date(2027, 1, 7, 9))
        _ = try await PlantCareActions.logCare(
            kind: .fertilizing, for: plant, date: now, soilWasMoist: true,
            settings: settings, context: context, now: now, calendar: calendar
        )
        _ = try await PlantCareActions.keepPreviousPlan(
            from: review, for: plant, settings: settings, context: context
        )
        XCTAssertEqual(plant.nextCareCheckDate, date(2027, 1, 5, 9))
        XCTAssertEqual(plant.fertilizingIntervalDays, 30)
        XCTAssertEqual(plant.lastFertilized, now)
        XCTAssertNotNil(event.observation)
    }

    func testPhotoReviewIgnoresUnsafeChanges() throws {
        let (_, _, plant) = try makeStore()
        XCTAssertThrowsError(try assessment(plant, confidence: "low"))
        for days in [7, 10, 13] {
            XCTAssertNil(try assessment(plant, checkDays: days).checkDays, "\(days) days")
        }
        XCTAssertNil(try assessment(plant, feedDays: 20).feedDays)
        XCTAssertNil(try assessment(plant, feedDays: 45).feedDays)
        let healthy = try assessment(plant, condition: "healthy", checkDays: 8, feedDays: 40)
        XCTAssertNil(healthy.checkDays)
        XCTAssertNil(healthy.feedDays)
        plant.growthState = .resting
        XCTAssertNil(try assessment(plant, feedDays: 40).feedDays)
        plant.growthState = .active
        plant.fertilizingIntervalDays = 0
        XCTAssertNil(try assessment(plant, feedDays: 10).feedDays)
    }

    func testPhotoReviewDoesNotOverwriteAPlanEditedMeanwhile() async throws {
        let (_, context, plant) = try makeStore()
        let now = date(2026, 12, 26)
        _ = try await PlantCareActions.apply(
            .dryAndWatered, to: plant, settings: settings, context: context, now: now, calendar: calendar
        )
        let event = try XCTUnwrap(plant.events.first)
        let review = try assessment(plant, checkDays: 8, feedDays: 40, now: now)
        plant.fertilizingIntervalDays = 60
        _ = try await PlantCareActions.apply(
            review, to: plant, event: event, settings: settings, context: context, now: now, calendar: calendar
        )
        XCTAssertEqual(plant.fertilizingIntervalDays, 60)
        XCTAssertEqual(plant.nextCareCheckDate, date(2027, 1, 5, 9))
        XCTAssertNotNil(event.observation)
    }

    func testDrynessRuleReadsAfterWaterOnlyWhen() throws {
        let (_, _, plant) = try makeStore()
        plant.wateringTrigger = "Water when most of the potting mix is dry"
        XCTAssertEqual(plant.drynessRule, "Most of the potting mix is dry")
        plant.wateringTrigger = "Top 3 cm dry"
        XCTAssertEqual(plant.drynessRule, "Top 3 cm dry")
        plant.wateringTrigger = "Water when the potting mix reaches the species-appropriate dryness"
        XCTAssertEqual(plant.soilCheckGuidance, Plant.defaultWateringTrigger)
    }

    private func assessment(
        _ plant: Plant, condition: String = "issue", confidence: String = "high",
        checkDays: Int = 0, feedDays: Int = 0, now: Date = .now
    ) throws -> PhotoAdjustment {
        try PhotoAdjustment(
            json: """
            {"observation":"Drooping leaves.","condition":"\(condition)","advice":"Move it out of direct sun.",\
            "confidence":"\(confidence)","checkDays":\(checkDays),"feedDays":\(feedDays)}
            """,
            context: PhotoContext(plant, settings: settings, now: now, calendar: calendar)
        )
    }

    private func makeStore(
        growthState: GrowthState = .automatic
    ) throws -> (ModelContainer, ModelContext, Plant) {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Plant.self,
            CareEvent.self,
            configurations: configuration
        )
        let context = ModelContext(container)
        let plant = Plant(
            commonName: "Test Plant",
            scientificName: "Planta testii",
            wateringIntervalDays: 10,
            wateringTrigger: "Top layer dry",
            fertilizingIntervalDays: 30,
            fertilizingNotes: "Follow the label",
            seasonalWatering: .init(spring: 10, summer: 10, autumn: 10, winter: 10),
            growthState: growthState
        )
        context.insert(plant)
        try context.save()
        return (container, context, plant)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour
        ))!
    }
}
