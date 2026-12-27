import SwiftData
import SwiftUI

/// Asks how the soil feels, one plant at a time. The first tap saves the answer.
struct CareCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Query private var plants: [Plant]

    let session: CareCheckSession

    @State private var index = 0
    @State private var watering: WateringSession?
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(session: CareCheckSession) {
        self.session = session
        _watering = State(initialValue: session.watering)
    }

    private var nextPlant: Plant? {
        guard index + 1 < session.plantIDs.count else { return nil }
        return plants.first { $0.id == session.plantIDs[index + 1] }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let watering {
                    WateringFollowUpView(
                        session: watering,
                        nextPlantName: nextPlant?.displayName,
                        next: advance,
                        undone: { self.watering = nil }
                    )
                } else if let plant = plants.first(where: { $0.id == session.plantIDs[index] }) {
                    question(plant)
                } else {
                    ContentUnavailableView("Plant not found", systemImage: "leaf")
                }
            }
            .background(BotanicalTheme.background)
            .navigationTitle(session.plantIDs.count > 1 ? "\(index + 1) of \(session.plantIDs.count)" : "Soil Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: close)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Plant details", systemImage: "info") { router.openPlant(session.plantIDs[index]) }
                }
            }
        }
        .errorAlert("Could not save", message: $errorMessage)
    }

    private func question(_ plant: Plant) -> some View {
        let isLargeText = dynamicTypeSize.isAccessibilitySize
        return ScrollView {
            VStack(spacing: 20) {
                // The photo gives way on small screens, so the dryness rule is always in view.
                PlantPhotoView(photoData: plant.photo, cornerRadius: BotanicalTheme.cardRadius)
                    .containerRelativeFrame(.vertical) { height, _ in
                        min(max(height - 260, 90), plant.photo == nil || isLargeText ? 140 : 240)
                    }
                VStack(spacing: 6) {
                    Text(plant.displayName)
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    CareStatusLabel(recommendation: settings.recommendation(for: plant))
                        .font(.subheadline)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Water only when")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(plant.drynessRule)
                        .font(.title3.weight(.semibold))
                    Text("Push a finger into the soil to feel it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .contentSurface()
                .accessibilityElement(children: .combine)
                if isLargeText { answers(plant) }
            }
            .padding(16)
        }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 0) {
                CareToastView()
                if !isLargeText { answers(plant).padding(.horizontal, 16).padding(.bottom, 8) }
            }
        }
        .disabled(isSaving)
        .id(plant.id)
    }

    private func answers(_ plant: Plant) -> some View {
        let recommendation = settings.recommendation(for: plant)
        let tiles = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 12) {
            Text("How does the soil feel?")
                .font(.headline)
            tiles {
                answer(.dryAndWatered, title: "Dry", detail: "I watered it", fill: BotanicalTheme.waterFill, plant: plant)
                answer(
                    .stillDamp, title: "Still damp", detail: dampDetail(plant, recommendation),
                    fill: BotanicalTheme.action, plant: plant
                )
            }
            .fixedSize(horizontal: false, vertical: true)
            if recommendation.status.isDue {
                Button(CareCheckOutcome.remindTomorrow.title) { Task { await save(.remindTomorrow, plant) } }
                    .font(.body.weight(.medium))
                    .frame(minHeight: 44)
            }
        }
    }

    private func answer(
        _ outcome: CareCheckOutcome, title: String, detail: String, fill: Color, plant: Plant
    ) -> some View {
        Button { Task { await save(outcome, plant) } } label: {
            VStack(spacing: 4) {
                Image(systemName: outcome.systemImage)
                    .font(.title2)
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.roundedRectangle(radius: BotanicalTheme.cardRadius))
        .tint(fill)
        .accessibilityLabel("\(title). \(detail)")
    }

    private func dampDetail(_ plant: Plant, _ recommendation: CareRecommendation) -> String {
        let days = CareRecommendationEngine.dampRecheckDays(predictedIntervalDays: recommendation.predictedIntervalDays)
        if case .upcoming(let planned) = recommendation.status, planned >= days { return "Keep the next check" }
        return days == 1 ? "Check again tomorrow" : "Check again in \(days) days"
    }

    private func save(_ outcome: CareCheckOutcome, _ plant: Plant) async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        let snapshot = settings.snapshot
        do {
            let receipt = try await PlantCareActions.apply(
                outcome, to: plant, settings: snapshot, context: modelContext
            )
            if outcome == .dryAndWatered {
                watering = WateringSession(plant: plant, receipt: receipt, settings: snapshot)
            } else {
                router.show(receipt.message) { [modelContext] in
                    try await PlantCareActions.undo(receipt, plant: plant, settings: snapshot, context: modelContext)
                }
                advance()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func close() {
        if let watering {
            router.show("\(watering.plant.displayName) watered.") { try await watering.undo() }
        }
        dismiss()
    }

    private func advance() {
        if nextPlant == nil {
            close()
        } else {
            watering = nil
            index += 1
        }
    }
}
