import SwiftData
import SwiftUI

struct PlantEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    let plant: Plant

    @State private var photo: Data?
    @State private var source: PhotoSource?
    @State private var commonName: String
    @State private var scientificName: String
    @State private var trigger: String
    @State private var light: LightLevel
    @State private var petSafety: String
    @State private var tip: String
    @State private var seasonal: SeasonalWatering
    @State private var feedingInterval: Int
    @State private var feedingNotes: String
    @State private var growthState: GrowthState
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(plant: Plant) {
        self.plant = plant
        _photo = State(initialValue: plant.photo)
        _commonName = State(initialValue: plant.commonName)
        _scientificName = State(initialValue: plant.scientificName)
        _trigger = State(initialValue: plant.soilCheckGuidance)
        _light = State(initialValue: LightLevel(rawValue: plant.lightRequirement) ?? .unknown)
        _petSafety = State(initialValue: plant.toxicityNote)
        _tip = State(initialValue: plant.careNote)
        _seasonal = State(initialValue: plant.seasonalWatering)
        _feedingInterval = State(initialValue: plant.fertilizingIntervalDays)
        _feedingNotes = State(initialValue: plant.fertilizingNotes)
        _growthState = State(initialValue: plant.growthState)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        PlantPhotoView(photoData: photo, maxPixels: 600)
                            .frame(width: 120, height: 120)
                        PhotoMenu(title: photo == nil ? "Add Photo" : "Change Photo", source: $source)
                            .fontWeight(.medium)
                            .frame(minHeight: 44)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    field("Name", text: $commonName, prompt: "Required")
                    field("Scientific name", text: $scientificName)
                        .textInputAutocapitalization(.never)
                }
                Section("When to water") {
                    TextField("Water when…", text: $trigger, axis: .vertical)
                }
                Section("Care guide") {
                    Picker("Light", selection: $light) {
                        ForEach(LightLevel.allCases) { Text($0.title).tag($0) }
                    }
                    field("Pet safety", text: $petSafety)
                    field("Tip", text: $tip)
                }
                Section("Feeding") {
                    Stepper(
                        feedingInterval == 0 ? "No reminders" : "Every \(feedingInterval) days",
                        value: $feedingInterval, in: 0...120
                    )
                    if feedingInterval > 0 {
                        Picker("Growth", selection: $growthState) {
                            ForEach(GrowthState.allCases) { Text($0.title).tag($0) }
                        }
                        field("Notes", text: $feedingNotes)
                    }
                }
                Section {
                    DisclosureGroup("Days between checks") {
                        ForEach(Season.allCases, id: \.self) { season in
                            Stepper(value: interval(for: season), in: 1...60) {
                                LabeledContent(season.displayName, value: "\(seasonal.interval(for: season)) days")
                            }
                        }
                    }
                } footer: {
                    Text("A starting point. Once you log a few waterings, Plants uses your plant’s own rhythm.")
                }
            }
            .navigationTitle("Edit Plant")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .interactiveDismissDisabled(hasChanges)
            .photoSource($source) { photo = $0 }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(isSaving || trimmed(commonName).isEmpty)
                }
            }
            .errorAlert("Could not save changes", message: $errorMessage)
        }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String = "Optional") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: text, axis: .vertical)
                .accessibilityLabel(title)
        }
    }

    private var hasChanges: Bool {
        photo != plant.photo || commonName != plant.commonName || scientificName != plant.scientificName
            || trigger != plant.soilCheckGuidance || light.rawValue != plant.lightRequirement
            || petSafety != plant.toxicityNote || tip != plant.careNote || seasonal != plant.seasonalWatering
            || feedingInterval != plant.fertilizingIntervalDays || feedingNotes != plant.fertilizingNotes
            || growthState != plant.growthState
    }

    private func interval(for season: Season) -> Binding<Int> {
        Binding(get: { seasonal.interval(for: season) }, set: { value in
            switch season {
            case .spring: seasonal.spring = value
            case .summer: seasonal.summer = value
            case .autumn: seasonal.autumn = value
            case .winter: seasonal.winter = value
            }
        })
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        plant.photo = photo
        plant.commonName = trimmed(commonName)
        plant.scientificName = trimmed(scientificName)
        plant.wateringTrigger = trimmed(trigger)
        plant.lightRequirement = light.rawValue
        plant.toxicityNote = trimmed(petSafety)
        plant.careNote = trimmed(tip)
        if plant.seasonalWatering != seasonal {
            plant.seasonalWatering = seasonal
            plant.updateEstimatedCheck(settings: settings.snapshot)
        }
        plant.fertilizingIntervalDays = feedingInterval
        plant.fertilizingNotes = trimmed(feedingNotes)
        plant.growthState = growthState

        do {
            try modelContext.saveCareChanges()
            await NotificationService.shared.scheduleSoilCheck(for: plant, settings: settings.snapshot)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
