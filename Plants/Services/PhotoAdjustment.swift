import Foundation

/// The care plan at the moment a watering photo goes to ChatGPT. Its suggestions only apply
/// while the plan still looks like this.
struct PhotoContext: Equatable {
    let id: UUID
    let name, species: String
    let watered, next, override: Date?
    let growth: GrowthState
    let season: Season
    let checkDays, feedDays: Int
    let baseline: SeasonalWatering
    let day: Date

    init(_ plant: Plant, settings: AppSettingsSnapshot, now: Date = .now, calendar: Calendar = .current) {
        let plan = CareRecommendationEngine.recommendation(
            for: plant.careInput(), hemisphere: settings.hemisphere, calendar: calendar, now: now
        )
        id = plant.id
        name = plant.commonName
        species = plant.scientificName
        watered = plant.lastWatered
        next = plant.nextCareCheckDate
        override = plant.checkOverrideAt
        growth = plant.growthState
        season = plan.season
        checkDays = plan.predictedIntervalDays
        feedDays = plant.fertilizingIntervalDays
        baseline = plant.seasonalWatering
        day = calendar.startOfDay(for: now)
    }

    var prompt: String {
        """
        The user found this plant's soil dry and just watered it. Look for visible problems: yellowing, brown tips \
        or edges, drooping, spots, pests, leggy growth, or damage.
        Plant label: \(name.prefix(100)), \(species.prefix(100)). Season: \(season.rawValue). \
        Growth setting: \(growth.rawValue).
        Next soil check: in \(checkDays) days. Feeding interval when growing: \(feedDays) days (0 means disabled).

        - observation: one short, plain sentence about what you see.
        - condition: "issue" only for a visible problem, otherwise "healthy".
        - advice: one short sentence with the safest next step for an issue, or an empty string. Name causes as \
        possibilities. Never claim to know how wet the soil is. Give no doses, products, or treatments.
        - checkDays: 0 to keep the next check. Only for visible evidence, up to 25% sooner for signs of thirst or \
        heat stress, or up to 25% later for signs of too much water.
        - feedDays: 0 to keep the interval, or up to 14 days longer when the plant looks stressed. Never shorten it, \
        enable disabled feeding, or change it for a resting plant.
        - confidence: "low", with 0 for both numbers, when the photo is unclear or does not show this plant.
        """
    }
}

/// What ChatGPT saw in a watering photo, with only the plan changes that are safe to apply.
struct PhotoAdjustment {
    let context: PhotoContext
    let finding: String
    let advice: String?
    let hasIssue: Bool
    let checkDays: Int?
    let feedDays: Int?

    var note: String {
        [finding, advice].compactMap(\.self).joined(separator: " ")
    }

    static var schema: [String: Any] {
        ["type": "object", "additionalProperties": false,
         "properties": ["observation": ["type": "string"],
                        "condition": ["type": "string", "enum": ["healthy", "issue"]] as [String: Any],
                        "advice": ["type": "string"],
                        "confidence": ["type": "string", "enum": ["low", "medium", "high"]] as [String: Any],
                        "checkDays": ["type": "integer"], "feedDays": ["type": "integer"]] as [String: Any],
         "required": ["observation", "condition", "advice", "confidence", "checkDays", "feedDays"]]
    }

    init(json: String, context: PhotoContext) throws {
        struct Assessment: Decodable {
            enum Condition: String, Decodable { case healthy, issue }
            let observation, advice: String
            let condition: Condition
            let confidence: IdentificationConfidence
            let checkDays, feedDays: Int
        }
        guard let result = try? JSONDecoder().decode(Assessment.self, from: Data(json.utf8)) else {
            throw ChatGPTError.response
        }
        guard result.confidence != .low else { throw PhotoAdjustmentError.unclear }
        let finding = result.observation.trimmingCharacters(in: .whitespacesAndNewlines)
        let advice = result.advice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(finding.count), advice.count <= 500 else { throw ChatGPTError.response }

        self.context = context
        self.finding = finding
        hasIssue = result.condition == .issue
        self.advice = hasIssue && !advice.isEmpty ? advice : nil

        let margin = context.checkDays / 4
        let allowedChecks = (context.checkDays - margin)...(context.checkDays + margin)
        checkDays = hasIssue && result.checkDays != context.checkDays && allowedChecks.contains(result.checkDays)
            ? result.checkDays : nil
        feedDays = hasIssue && context.growth != .resting && context.feedDays > 0
            && result.feedDays > context.feedDays && result.feedDays <= min(120, context.feedDays + 14)
            ? result.feedDays : nil
    }

    func matches(_ plant: Plant, settings: AppSettingsSnapshot, now: Date, calendar: Calendar) -> Bool {
        context == PhotoContext(plant, settings: settings, now: now, calendar: calendar)
    }
}

enum PhotoAdjustmentError: LocalizedError {
    case unclear

    var errorDescription: String? {
        "ChatGPT couldn’t judge this photo. Try a closer one in good light."
    }
}
