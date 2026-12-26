import PhotosUI
import SwiftData
import SwiftUI

struct WateringView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.modelContext) private var context
    let plant: Plant
    let onSave: (CareActionReceipt) -> Void
    private let chat = ChatGPT.shared
    @State private var growing = false
    @State private var fed = false
    @State private var photo: Data?
    @State private var selection: PhotosPickerItem?
    @State private var captured: UIImage?
    @State private var camera = false
    @State private var analyzing = false
    @State private var loading = false
    @State private var saving = false
    @State private var analysis: PhotoAdjustment?
    @State private var applyChanges = false
    @State private var error: String?
    @State private var photoError: String?

    private var recommendation: CareRecommendation { settings.recommendation(for: plant) }
    private var canFeed: Bool {
        recommendation.fertilizerDue && (plant.growthState == .active || growing)
    }

    var body: some View {
        ScrollViewReader { proxy in
            form
                .onChange(of: analysis != nil) {
                    if analysis != nil {
                        withAnimation { proxy.scrollTo("review", anchor: .top) }
                    }
                }
        }
    }

    private var form: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    PlantPhotoView(photoData: plant.photo, cornerRadius: 12).frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(plant.commonName).font(.headline)
                        Text("Soil checked · Watered today").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            feeding
            Section {
                if let photo {
                    PlantPhotoView(photoData: photo, cornerRadius: 16)
                        .frame(maxWidth: .infinity).frame(height: 190).clipped()
                    if chat.connected {
                        Button { Task { await analyze(photo) } } label: {
                            if analyzing { ProgressView("Checking photo…") }
                            else { Label("Analyze with ChatGPT", systemImage: "sparkles") }
                        }
                        .disabled(chat.busy || analyzing)
                    } else {
                        Button("Continue with ChatGPT") {
                            Task {
                                do { try await chat.connect() }
                                catch OpenRouterConnectionError.cancelled {}
                                catch { photoError = error.localizedDescription }
                            }
                        }
                        .disabled(chat.busy)
                    }
                    Button("Remove photo", role: .destructive) {
                        self.photo = nil
                        analysis = nil
                        applyChanges = false
                        photoError = nil
                    }.disabled(analyzing)
                } else {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { camera = true } label: { Label("Take Photo", systemImage: "camera") }
                    }
                    PhotosPicker(selection: $selection, matching: .images) {
                        Label("Choose Photo", systemImage: "photo.on.rectangle")
                    }.disabled(loading)
                    if loading { ProgressView() }
                }
                if let photoError { Text(photoError).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text("Progress photo · Optional")
            } footer: {
                if photo == nil {
                    Text("Save a photo in this plant’s history to track changes over time.")
                } else {
                    Text("Analysis shares the photo, plant name, season, growth setting and care intervals with ChatGPT. Skip it to keep the photo on this device.")
                    if chat.connected {
                        Link("Using ChatGPT plan · Manage usage", destination: ChatGPT.usageURL)
                    }
                }
            }
            if let analysis {
                Section("Photo review") {
                    Text(analysis.summary)
                        .id("review")
                    if let days = analysis.checkDays {
                        LabeledContent("Next soil check", value: "\(analysis.context.checkDays) → \(days) days")
                    }
                    if let days = analysis.feedDays {
                        LabeledContent("Feeding interval", value: "\(analysis.context.feedDays) → \(days) days")
                    }
                    if analysis.feedDays != nil || analysis.checkDays != nil {
                        Toggle("Apply with watering", isOn: $applyChanges)
                        Text("Soil timing applies once. Feeding intervals stay in your plan until you edit them.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Label("Keep your current plan", systemImage: "checkmark.circle")
                    }
                }
            }
        }
        .navigationTitle("Log watering")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .safeAreaBar(edge: .bottom) {
            Button { Task { await save() } } label: {
                Label(fed && canFeed ? "Log watering and feeding" : "Log watering", systemImage: "drop.fill")
                    .frame(maxWidth: .infinity).fontWeight(.semibold)
            }
            .buttonStyle(.glassProminent).tint(BotanicalTheme.water).controlSize(.large)
            .disabled(saving || analyzing || loading)
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
        .fullScreenCover(isPresented: $camera) { CameraPicker(image: $captured).ignoresSafeArea() }
        .onChange(of: captured) {
            guard let captured else { return }
            process(captured)
            self.captured = nil
        }
        .task(id: selection) {
            guard let selection else { return }
            loading = true
            defer { loading = false; self.selection = nil }
            let data = try? await selection.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            process(data.flatMap { UIImage(data: $0) })
        }
        .alert("Could not log watering", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private var feeding: some View {
        Section {
            if recommendation.fertilizerDue {
                if plant.growthState == .automatic {
                    Toggle("I see new growth", isOn: $growing)
                        .onChange(of: growing) { if !growing { fed = false } }
                }
                Toggle("I added fertilizer", isOn: $fed).disabled(!canFeed)
            } else if plant.fertilizingIntervalDays == 0 {
                Text("Reminders are off. Set a feeding interval in Edit Plant.")
            } else if plant.growthState == .resting {
                Text("Paused while resting")
            } else if let last = plant.lastFertilized,
                      let date = Calendar.current.date(byAdding: .day, value: plant.fertilizingIntervalDays, to: last) {
                LabeledContent("Check again from", value: date.formatted(date: .abbreviated, time: .omitted))
            }
        } header: {
            Label(recommendation.fertilizerDue ? "Feeding check due" : "Feeding", systemImage: "leaf.fill")
                .foregroundStyle(BotanicalTheme.tint)
        } footer: {
            if recommendation.fertilizerDue {
                Text("Feed only during active growth, with moist soil. Follow the fertilizer label. This choice applies only today.")
            }
        }
    }

    private func process(_ image: UIImage?) {
        photo = image.flatMap(PhotoProcessor.process)
        photoError = photo == nil ? "Couldn’t load that photo. Try another." : nil
    }

    private func analyze(_ data: Data) async {
        analyzing = true
        defer { analyzing = false }
        photoError = nil
        analysis = nil
        applyChanges = false
        let snapshot = PhotoContext(plant, settings: settings.snapshot)
        do {
            let json = try await chat.inspect(photo: data, prompt: snapshot.prompt, schema: PhotoAdjustment.schema)
            let result = try PhotoAdjustment(json: json, context: snapshot)
            guard result.matches(plant, settings: settings.snapshot, now: .now, calendar: .current) else {
                throw CareActionError.stalePhoto
            }
            analysis = result
        } catch { photoError = error.localizedDescription }
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let receipt = try await PlantCareActions.apply(
                .dryAndWatered, to: plant, includeFertilizer: fed && canFeed,
                confirmedGrowthState: growing ? .active : nil, photo: photo,
                adjustment: applyChanges ? analysis : nil, settings: settings.snapshot, context: context
            )
            onSave(receipt)
        } catch { self.error = error.localizedDescription }
    }
}
