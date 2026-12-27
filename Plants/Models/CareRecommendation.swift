import Foundation

enum CareCheckOutcome: String, CaseIterable, Codable, Sendable, Identifiable {
    case dryAndWatered
    case stillDamp
    case remindTomorrow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dryAndWatered: "Dry, I watered it"
        case .stillDamp: "Still damp"
        case .remindTomorrow: "Remind me tomorrow"
        }
    }

    var systemImage: String {
        switch self {
        case .dryAndWatered: "drop.fill"
        case .stillDamp: "drop.degreesign"
        case .remindTomorrow: "clock.arrow.circlepath"
        }
    }
}

enum GrowthState: String, CaseIterable, Codable, Sendable, Identifiable {
    case automatic
    case active
    case resting

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Follow the season"
        case .active: "Growing now"
        case .resting: "Resting"
        }
    }
}

enum CareDueStatus: Equatable, Sendable {
    case overdue(days: Int)
    case today
    case upcoming(days: Int)

    var relativeDay: String {
        switch self {
        case .overdue(let days): days == 1 ? "due yesterday" : "due \(days) days ago"
        case .today: "today"
        case .upcoming(let days): days == 1 ? "tomorrow" : "in \(days) days"
        }
    }

    var isDue: Bool {
        switch self {
        case .overdue, .today: true
        case .upcoming: false
        }
    }
}

struct CareRecommendation: Equatable, Sendable {
    let status: CareDueStatus
    let dueDate: Date
    let predictedIntervalDays: Int
    let learnedCycleCount: Int
    let reason: String
    let season: Season
    let fertilizerDue: Bool
    let fertilizerActive: Bool
    let availableActions: [CareCheckOutcome]

    var displayStatus: String {
        if case .upcoming(let days) = status, days > 7 {
            return "Check \(dueDate.formatted(.dateTime.month(.abbreviated).day()))"
        }
        return "Check \(status.relativeDay)"
    }
}

struct CareEventSnapshot: Equatable, Sendable {
    let kind: CareEventKind
    let date: Date
}

struct CareRecommendationInput: Equatable, Sendable {
    let seasonalWatering: SeasonalWatering
    let events: [CareEventSnapshot]
    let lastWatered: Date?
    let lastFertilized: Date?
    let nextCareCheckDate: Date?
    let fertilizingIntervalDays: Int
    let growthState: GrowthState
}
