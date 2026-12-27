import Foundation
import Observation
import SwiftData

/// One logged watering and what can follow it: a photo check and feeding.
/// The check keeps running after its screen closes, so nobody has to wait for ChatGPT.
@MainActor
@Observable
final class WateringSession {
    enum PhotoState {
        case none
        case saved
        case checking
        case reviewed(PhotoAdjustment, changes: PlanChanges?)
        case failed(String, needsSignIn: Bool)
    }

    /// The plan before and after a photo check.
    struct PlanChanges {
        var check: (before: String, after: String)?
        var feeding: (before: Int, after: Int)?
        fileprivate let receipt: CareActionReceipt
    }

    let plant: Plant
    private(set) var receipt: CareActionReceipt
    private(set) var photo: Data?
    private(set) var photoState = PhotoState.none
    private(set) var fed = false
    var isOnScreen = false

    private let settings: AppSettingsSnapshot
    /// ChatGPT handles one photo at a time, so checks for several plants wait in line.
    private static var lastCheck: Task<Void, Never>?

    init(plant: Plant, receipt: CareActionReceipt, settings: AppSettingsSnapshot) {
        self.plant = plant
        self.receipt = receipt
        self.settings = settings
    }

    private var context: ModelContext? {
        plant.isDeleted ? nil : plant.modelContext
    }

    private var event: CareEvent? {
        guard context != nil else { return nil }
        return plant.events.first { $0.id == receipt.insertedEventIDs.first }
    }

    /// Saves the photo with the watering, then checks it when ChatGPT is connected.
    func add(photo data: Data) throws {
        guard let context, let event else { return }
        event.photo = data
        event.observation = nil
        try context.saveCareChanges()
        photo = data
        photoState = .saved
        if ChatGPT.shared.connected { checkPhoto() }
    }

    func connectAndCheck() async throws {
        do {
            try await ChatGPT.shared.connect()
        } catch ChatGPTBrowserError.cancelled {
            return
        }
        checkPhoto()
    }

    func checkPhoto() {
        guard let photo else { return }
        photoState = .checking
        let previous = Self.lastCheck
        Self.lastCheck = Task {
            await previous?.value
            await review(photo)
        }
    }

    private func review(_ data: Data) async {
        guard event != nil, photo == data else { return }
        let snapshot = PhotoContext(plant, settings: settings)
        let oldCheck = plant.nextCheckText
        let oldFeeding = plant.fertilizingIntervalDays
        do {
            let json = try await ChatGPT.shared.inspect(
                photo: data, prompt: snapshot.prompt, schema: PhotoAdjustment.schema
            )
            let result = try PhotoAdjustment(json: json, context: snapshot)
            // The watering may have been undone, or the photo replaced, while ChatGPT was looking.
            guard let context, let event, photo == data else { return }
            let applied = try await PlantCareActions.apply(
                result, to: plant, event: event, settings: settings, context: context
            )
            receipt = receipt.including(applied)
            var changes = PlanChanges(receipt: applied)
            if plant.nextCheckText != oldCheck { changes.check = (oldCheck, plant.nextCheckText) }
            if plant.fertilizingIntervalDays != oldFeeding {
                changes.feeding = (oldFeeding, plant.fertilizingIntervalDays)
            }
            let changed = changes.check != nil || changes.feeding != nil
            photoState = .reviewed(result, changes: changed ? changes : nil)
            announce(result, changed: changed)
        } catch {
            guard event != nil, photo == data else { return }
            photoState = .failed(
                error.localizedDescription, needsSignIn: (error as? ChatGPTError)?.needsSignIn == true
            )
            if !isOnScreen {
                AppRouter.shared.show(
                    "Couldn’t check the photo of \(plant.displayName). It’s saved in its history.", needsAttention: true
                )
            }
        }
    }

    private func announce(_ result: PhotoAdjustment, changed: Bool) {
        guard !isOnScreen else { return }
        let message = "\(plant.displayName): \(result.finding)"
        if changed {
            AppRouter.shared.show(message + " Care plan updated.", needsAttention: result.hasIssue) {
                try await self.keepPreviousPlan()
            }
        } else {
            AppRouter.shared.show(message, needsAttention: result.hasIssue)
        }
    }

    func keepPreviousPlan() async throws {
        guard let context, case .reviewed(let result, let changes?) = photoState else { return }
        receipt = receipt.including(try await PlantCareActions.keepPreviousPlan(
            from: changes.receipt, for: plant, settings: settings, context: context
        ))
        photoState = .reviewed(result, changes: nil)
    }

    func logFeeding() async throws {
        guard let context, !fed else { return }
        receipt = receipt.including(try await PlantCareActions.logCare(
            kind: .fertilizing, for: plant, date: .now, soilWasMoist: true, settings: settings, context: context
        ))
        fed = true
    }

    /// Removes the watering with its photo, plan changes and feeding.
    func undo() async throws {
        guard let context else { return }
        try await PlantCareActions.undo(receipt, plant: plant, settings: settings, context: context)
    }
}
