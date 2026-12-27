import XCTest
@testable import Plants

final class CareRecommendationEngineTests: XCTestCase {
    private var zurichCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar
    }

    func testSeasonMappingUsesHemisphere() {
        let march = date(2026, 3, 21)
        let december = date(2026, 12, 21)

        XCTAssertEqual(Season.current(for: march, hemisphere: .northern, calendar: zurichCalendar), .spring)
        XCTAssertEqual(Season.current(for: march, hemisphere: .southern, calendar: zurichCalendar), .autumn)
        XCTAssertEqual(Season.current(for: december, hemisphere: .northern, calendar: zurichCalendar), .winter)
        XCTAssertEqual(Season.current(for: december, hemisphere: .southern, calendar: zurichCalendar), .summer)
    }

    func testSeasonUsesLocalGregorianMonthEvenWithAnotherDisplayCalendar() {
        var calendar = Calendar(identifier: .persian)
        calendar.timeZone = zurichCalendar.timeZone
        let august = date(2026, 8, 1)
        XCTAssertEqual(Season.current(for: august, calendar: calendar), .summer)
        XCTAssertEqual(Season.current(for: august, hemisphere: .southern, calendar: calendar), .winter)
    }

    func testLearnedIntervalUsesMedianOfLastThreeCurrentSeasonCycles() {
        let events = [
            date(2026, 5, 1),
            date(2026, 6, 1),
            date(2026, 6, 25),
            date(2026, 6, 7),
            date(2026, 6, 15)
        ].map { CareEventSnapshot(kind: .watering, date: $0) }

        let result = CareRecommendationEngine.learnedInterval(
            from: events,
            for: .summer,
            hemisphere: .northern,
            calendar: zurichCalendar
        )

        XCTAssertEqual(result.interval, 8)
        XCTAssertEqual(result.count, 3)
    }

    func testLearningRequiresTwoValidCyclesAndIgnoresSameDayDuplicates() {
        let oneCycle = [date(2026, 6, 1), date(2026, 6, 8)]
            .map { CareEventSnapshot(kind: .watering, date: $0) }
        let initial = CareRecommendationEngine.learnedInterval(
            from: oneCycle,
            for: .summer,
            hemisphere: .northern,
            calendar: zurichCalendar
        )
        XCTAssertNil(initial.interval)
        XCTAssertEqual(initial.count, 1)

        let duplicates = [
            date(2026, 6, 1, 8),
            date(2026, 6, 1, 18),
            date(2026, 6, 8),
            date(2026, 6, 16)
        ].map { CareEventSnapshot(kind: .watering, date: $0) }
        let learned = CareRecommendationEngine.learnedInterval(
            from: duplicates,
            for: .summer,
            hemisphere: .northern,
            calendar: zurichCalendar
        )
        XCTAssertEqual(learned.interval, 8)
        XCTAssertEqual(learned.count, 2)
    }

    func testCycleIsAssignedToSeasonOfLaterWatering() {
        let events = [
            date(2026, 5, 25),
            date(2026, 6, 5),
            date(2026, 6, 15)
        ].map { CareEventSnapshot(kind: .watering, date: $0) }

        let summer = CareRecommendationEngine.learnedInterval(
            from: events,
            for: .summer,
            hemisphere: .northern,
            calendar: zurichCalendar
        )
        let spring = CareRecommendationEngine.learnedInterval(
            from: events,
            for: .spring,
            hemisphere: .northern,
            calendar: zurichCalendar
        )

        XCTAssertEqual(summer.interval, 11)
        XCTAssertEqual(summer.count, 2)
        XCTAssertNil(spring.interval)
    }

    func testDampSoilRecheckUsesTwentyPercentWithClamp() {
        XCTAssertEqual(CareRecommendationEngine.dampRecheckDays(predictedIntervalDays: 3), 1)
        XCTAssertEqual(CareRecommendationEngine.dampRecheckDays(predictedIntervalDays: 10), 2)
        XCTAssertEqual(CareRecommendationEngine.dampRecheckDays(predictedIntervalDays: 45), 3)
    }

    func testFertilizerGrowthStates() {
        XCTAssertTrue(CareRecommendationEngine.isFertilizerActive(growthState: .active, season: .winter))
        XCTAssertFalse(CareRecommendationEngine.isFertilizerActive(growthState: .resting, season: .summer))
        XCTAssertTrue(CareRecommendationEngine.isFertilizerActive(growthState: .automatic, season: .summer))
        XCTAssertFalse(CareRecommendationEngine.isFertilizerActive(growthState: .automatic, season: .winter))
    }

    func testFertilizerIsDueOnTheLocalDayEvenBeforeThePreviousFeedingHour() {
        let plant = Plant(commonName: "Fern", scientificName: "", wateringIntervalDays: 7,
                          fertilizingIntervalDays: 7)
        plant.lastFertilized = date(2026, 3, 25, 20)
        for (now, due) in [(date(2026, 3, 31, 23), false), (date(2026, 4, 1, 8), true)] {
            let result = CareRecommendationEngine.recommendation(
                for: plant.careInput(), hemisphere: .northern, calendar: zurichCalendar, now: now
            )
            XCTAssertEqual(result.fertilizerDue, due)
        }
    }

    func testUnknownLastWateredIsDueToday() {
        let now = date(2026, 8, 23, 14)
        let recommendation = CareRecommendationEngine.recommendation(
            for: input(lastWatered: nil),
            hemisphere: .northern,
            calendar: zurichCalendar,
            now: now
        )

        XCTAssertEqual(recommendation.status, .today)
        XCTAssertTrue(zurichCalendar.isDate(recommendation.dueDate, inSameDayAs: now))
    }

    func testReminderTimeSurvivesDSTBoundary() {
        let beforeDST = date(2026, 3, 28, 9)
        let reminder = CareRecommendationEngine.reminderDate(
            addingDays: 1,
            to: beforeDST,
            hour: 9,
            calendar: zurichCalendar
        )
        let components = zurichCalendar.dateComponents([.year, .month, .day, .hour], from: reminder)

        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 3)
        XCTAssertEqual(components.day, 29)
        XCTAssertEqual(components.hour, 9)
        XCTAssertEqual(reminder.timeIntervalSince(beforeDST), 23 * 60 * 60, accuracy: 1)
    }

    func testNotificationIdentifierReplacesPerPlant() {
        let plantID = UUID()
        XCTAssertEqual(
            NotificationService.notificationIdentifier(for: plantID),
            NotificationService.notificationIdentifier(for: plantID)
        )
        XCTAssertNotEqual(
            NotificationService.notificationIdentifier(for: plantID),
            NotificationService.notificationIdentifier(for: UUID())
        )
    }

    func testReminderUsesNewLocalTimeAndRepeatsWhenItsTimeHasPassed() {
        let settings = AppSettingsSnapshot(
            hemisphere: .northern, reminderHour: 14, reminderMinute: 30, hapticsEnabled: false
        )
        let movedLater = NotificationService.reminderComponents(
            for: date(2026, 6, 1, 9), settings: settings, now: date(2026, 6, 1, 12), calendar: zurichCalendar
        )
        XCTAssertEqual(movedLater, DateComponents(year: 2026, month: 6, day: 1, hour: 14, minute: 30))
        // A check that is already due keeps reminding: today if the time is still ahead, else tomorrow.
        XCTAssertEqual(NotificationService.reminderComponents(
            for: date(2026, 6, 1, 18), settings: settings, now: date(2026, 6, 1, 15), calendar: zurichCalendar
        ), DateComponents(year: 2026, month: 6, day: 2, hour: 14, minute: 30))
        XCTAssertEqual(NotificationService.reminderComponents(
            for: date(2026, 5, 28), settings: settings, now: date(2026, 6, 1, 9), calendar: zurichCalendar
        ), DateComponents(year: 2026, month: 6, day: 1, hour: 14, minute: 30))
    }

    func testNotificationUsesFirstValidTimeInSpringDSTGap() {
        let settings = AppSettingsSnapshot(
            hemisphere: .northern, reminderHour: 2, reminderMinute: 30, hapticsEnabled: false
        )
        let trigger = NotificationService.reminderComponents(
            for: date(2026, 3, 29), settings: settings, now: date(2026, 3, 28), calendar: zurichCalendar
        )
        XCTAssertEqual(trigger.day, 29)
        XCTAssertEqual(trigger.hour, 3)
        XCTAssertEqual(trigger.minute, 0)
    }

    func testDisplayStatusUsesRelativeCopyForOneWeekThenShortDate() {
        let tomorrow = recommendation(status: .upcoming(days: 1), dueDate: date(2026, 8, 24))
        let thisWeek = recommendation(status: .upcoming(days: 6), dueDate: date(2026, 8, 29))
        let laterDate = date(2026, 9, 4)
        let later = recommendation(status: .upcoming(days: 12), dueDate: laterDate)

        XCTAssertEqual(tomorrow.displayStatus, "Check tomorrow")
        XCTAssertEqual(thisWeek.displayStatus, "Check in 6 days")
        XCTAssertEqual(
            later.displayStatus,
            "Check \(laterDate.formatted(.dateTime.month(.abbreviated).day()))"
        )
    }

    private func input(lastWatered: Date?) -> CareRecommendationInput {
        CareRecommendationInput(
            seasonalWatering: .init(spring: 8, summer: 7, autumn: 10, winter: 14),
            events: [],
            lastWatered: lastWatered,
            lastFertilized: nil,
            nextCareCheckDate: nil,
            fertilizingIntervalDays: 30,
            growthState: .automatic
        )
    }

    private func recommendation(status: CareDueStatus, dueDate: Date) -> CareRecommendation {
        CareRecommendation(
            status: status,
            dueDate: dueDate,
            predictedIntervalDays: 10,
            learnedCycleCount: 0,
            reason: "Test",
            season: .summer,
            fertilizerDue: false,
            fertilizerActive: true,
            availableActions: CareCheckOutcome.allCases
        )
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        zurichCalendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour
        ))!
    }
}
