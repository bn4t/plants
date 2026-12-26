import Foundation

/// Capture the inputs when the user requests analysis, before the network round trip.
struct PhotoContext: Equatable {
    let id: UUID
    let name, species: String
    let watered, fed, next, override: Date?
    let growth: GrowthState
    let season: Season
    let checkDays, feedDays: Int
    let baseline: SeasonalWatering
    let day: Date

    init(_ plant: Plant, settings: AppSettingsSnapshot, now: Date = .now, calendar: Calendar = .current) {
        // Preview the new cycle before asking for changes. Saving this watering can
        // replace the seasonal estimate with a shorter learned interval.
        let input = plant.careInput()
        let currentSeason = Season.current(for: now, hemisphere: settings.hemisphere, calendar: calendar)
        let learned = CareRecommendationEngine.learnedInterval(
            from: input.events + [CareEventSnapshot(kind: .watering, date: now)],
            for: currentSeason, hemisphere: settings.hemisphere, calendar: calendar
        )
        id = plant.id
        name = plant.commonName
        species = plant.scientificName
        watered = plant.lastWatered
        fed = plant.lastFertilized
        next = plant.nextCareCheckDate
        override = plant.checkOverrideAt
        growth = plant.growthState
        season = currentSeason
        checkDays = learned.interval ?? input.seasonalWatering.interval(for: currentSeason)
        feedDays = plant.fertilizingIntervalDays
        baseline = plant.seasonalWatering
        day = calendar.startOfDay(for: now)
    }

    var prompt: String {
        """
        The user has checked dry soil and is logging watering today. Plant label: \(name.prefix(100)), \(species.prefix(100)).
        Season: \(season.rawValue). Growth setting: \(growth.rawValue). Current soil check estimate: \(checkDays) days.
        Feeding interval when growing: \(feedDays) days (0 means disabled).
        Describe only visible plant condition in one short sentence. Never infer soil moisture, nutrient deficiency,
        a diagnosis or the need to feed from appearance alone. Do not give dosing or treatment instructions.
        If unsure, unrelated, or unclear, use low confidence and zero for both intervals.
        Return 0 to keep timing. Only if visible evidence warrants it, suggest an earlier soil check
        within 25% of the estimate or lengthen the feeding interval by at most 14 days for stress.
        Never enable disabled feeding or change resting plants' feeding. Explain the reason briefly in observation.
        """
    }
}

struct PhotoAdjustment {
    let context: PhotoContext
    let summary: String
    let checkDays: Int?
    let feedDays: Int?

    static var schema: [String: Any] {
        ["type": "object", "additionalProperties": false,
         "properties": ["observation": ["type": "string"],
                        "confidence": ["type": "string", "enum": ["low", "medium", "high"]] as [String: Any],
                        "checkDays": ["type": "integer"], "feedDays": ["type": "integer"]] as [String: Any],
         "required": ["observation", "confidence", "checkDays", "feedDays"]]
    }

    init(json: String, context: PhotoContext) throws {
        struct Assessment: Decodable {
            let observation: String
            let confidence: IdentificationConfidence
            let checkDays, feedDays: Int
        }
        guard let suggestion = try? JSONDecoder().decode(Assessment.self, from: Data(json.utf8)),
              suggestion.confidence != .low else { throw ChatGPTError.response }
        let text = suggestion.observation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(text.count) else { throw ChatGPTError.response }
        self.context = context
        summary = text
        let earliest = context.checkDays - context.checkDays / 4
        checkDays = (earliest..<context.checkDays).contains(suggestion.checkDays) ? suggestion.checkDays : nil
        feedDays = context.growth != .resting && context.feedDays > 0 && suggestion.feedDays > context.feedDays
            && suggestion.feedDays <= min(120, context.feedDays + 14) ? suggestion.feedDays : nil
    }

    func matches(_ plant: Plant, settings: AppSettingsSnapshot, now: Date, calendar: Calendar) -> Bool {
        context == PhotoContext(plant, settings: settings, now: now, calendar: calendar)
    }
}
