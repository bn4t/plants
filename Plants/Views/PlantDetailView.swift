import SwiftData
import SwiftUI

struct PlantDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router

    let plant: Plant

    @State private var source: PhotoSource?
    @State private var showingDeleteConfirmation = false
    @State private var errorMessage: String?
    @State private var showsBarTitle = false

    private var recommendation: CareRecommendation {
        settings.recommendation(for: plant)
    }

    private var photoHeight: CGFloat {
        plant.photo == nil ? 220 : 360
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                photo
                Group {
                    name
                    soilCheck
                    latestPhotoCheck
                    careGuide
                    PlantHistoryCard(plant: plant)
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 24)
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top >= photoHeight
        } action: { _, isPastPhoto in
            withAnimation(.easeInOut(duration: 0.15)) { showsBarTitle = isPastPhoto }
        }
        .background(BotanicalTheme.background)
        .ignoresSafeArea(edges: .top)
        .navigationTitle(plant.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(plant.displayName)
                    .font(.headline)
                    .lineLimit(1)
                    .opacity(showsBarTitle ? 1 : 0)
                    .accessibilityHidden(!showsBarTitle)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Plant options", systemImage: "ellipsis") {
                    Button("Edit Plant", systemImage: "pencil") { router.sheet = .edit(plant.id) }
                    Button("Delete Plant", systemImage: "trash", role: .destructive) {
                        showingDeleteConfirmation = true
                    }
                }
            }
        }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 0) {
                CareToastView()
                actionBar
            }
        }
        .photoSource($source, onPick: setPhoto)
        .alert("Delete \(plant.displayName)?", isPresented: $showingDeleteConfirmation) {
            Button("Delete", role: .destructive, action: deletePlant)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes its photos and care history too. You can’t undo it.")
        }
        .errorAlert("Something went wrong", message: $errorMessage)
    }

    private var photo: some View {
        PlantPhotoView(photoData: plant.photo, cornerRadius: 0)
            .frame(height: photoHeight)
            .overlay(alignment: .bottom) {
                if plant.photo == nil {
                    PhotoMenu(title: "Add Photo", source: $source)
                        .buttonStyle(.glass)
                        .padding(.bottom, 16)
                }
            }
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(plant.displayName)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            if !plant.scientificName.isEmpty {
                Text(plant.scientificName)
                    .font(.body.italic())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var soilCheck: some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        let day = recommendation.status.relativeDay
        return VStack(alignment: .leading, spacing: 14) {
            columns {
                fact("Next check", plant.nextCheckText, detail: day.prefix(1).uppercased() + day.dropFirst(),
                     color: recommendation.status.isDue ? BotanicalTheme.attention : .secondary)
                if let watered = plant.lastWatered {
                    fact("Last watered", watered.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                         detail: Self.daysAgo(watered, from: settings.today))
                } else {
                    fact("Last watered", "Not logged yet", detail: nil)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Water only when")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(plant.drynessRule)
                    .font(.title3.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
            Text(plant.checkOverrideAt == nil
                 ? recommendation.reason
                 : "Your last answer or photo moved this check. The usual rhythm is about every \(recommendation.predictedIntervalDays) days.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .contentSurface()
    }

    private func fact(_ title: String, _ value: String, detail: String?, color: Color = .secondary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private static func daysAgo(_ date: Date, from today: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
        return switch days {
        case ...0: "Today"
        case 1: "Yesterday"
        default: "\(days) days ago"
        }
    }

    @ViewBuilder
    private var latestPhotoCheck: some View {
        if let event = plant.latestPhotoCheck, let note = event.observation {
            Button { router.sheet = .history(plant.id) } label: {
                HStack(alignment: .top, spacing: 14) {
                    PlantPhotoView(photoData: event.photo, maxPixels: 256)
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        CardTitle("Latest photo check")
                        Text(note)
                            .font(.subheadline)
                        Text(event.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                }
                .contentSurface()
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
        }
    }

    private var careGuide: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle("Care guide")
            FactRow(title: "Light", value: LightLevel.title(for: plant.lightRequirement), systemImage: "sun.max")
            FactRow(
                title: "Pet safety", value: plant.toxicityNote.isEmpty ? "Not known" : plant.toxicityNote,
                systemImage: "pawprint"
            )
            FactRow(title: "Feeding", value: feedingText, systemImage: "leaf.fill", color: BotanicalTheme.feeding)
            if !plant.careNote.isEmpty {
                FactRow(title: "Tip", value: plant.careNote, systemImage: "lightbulb")
            }
        }
        .contentSurface()
    }

    private var feedingText: String {
        if plant.fertilizingIntervalDays == 0 { return "No reminders" }
        if plant.growthState == .resting { return "Paused while the plant rests" }
        let schedule: String
        if recommendation.fertilizerDue {
            schedule = "Due with the next watering, if you see new growth"
        } else {
            let next = Calendar.current.date(
                byAdding: .day, value: plant.fertilizingIntervalDays, to: plant.lastFertilized ?? .now
            ) ?? .now
            schedule = "Next from \(next.formatted(.dateTime.month(.abbreviated).day()))"
        }
        return plant.fertilizingNotes.isEmpty ? schedule : "\(schedule). \(plant.fertilizingNotes)"
    }

    private var actionBar: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button { router.check([plant.id]) } label: {
                Text("Check Soil").fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .prominentAction()
            Button { router.sheet = .logCare(plant.id) } label: {
                Text("Log Past Care").fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func setPhoto(_ data: Data) {
        plant.photo = data
        do {
            try modelContext.saveCareChanges()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deletePlant() {
        dismiss()
        do {
            try PlantCareActions.delete(plant, context: modelContext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The light values ChatGPT may return, in plain words.
enum LightLevel: String, CaseIterable, Identifiable {
    case unknown = ""
    case low
    case medium
    case brightIndirect = "bright_indirect"
    case directSun = "direct_sun"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unknown: "Not known"
        case .low: "Low light"
        case .medium: "Medium light"
        case .brightIndirect: "Bright light, no direct sun"
        case .directSun: "Direct sun"
        }
    }

    static func title(for rawValue: String) -> String {
        (LightLevel(rawValue: rawValue) ?? .unknown).title
    }
}

struct PhotoMenu: View {
    let title: String
    @Binding var source: PhotoSource?

    var body: some View {
        Menu {
            if PhotoSource.hasCamera {
                Button("Take Photo", systemImage: "camera") { source = .camera }
            }
            Button("Choose from Library", systemImage: "photo.on.rectangle") { source = .library }
        } label: {
            Label(title, systemImage: "camera")
        }
    }
}
