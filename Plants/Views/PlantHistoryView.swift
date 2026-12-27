import SwiftData
import SwiftUI

struct PlantHistoryCard: View {
    @Environment(AppRouter.self) private var router
    let plant: Plant

    var body: some View {
        let events = plant.events.sorted { $0.date > $1.date }
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("Recent care")
            if events.isEmpty {
                Text("Waterings and photos will show up here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(events.prefix(3)) { CareEventRow(event: $0) }
                Button("See All") { router.sheet = .history(plant.id) }
                    .fontWeight(.medium)
                    .frame(minHeight: 44)
            }
        }
        .contentSurface()
    }
}

struct PlantHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings

    let plant: Plant
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(plant.events.sorted { $0.date > $1.date }) { event in
                        Group {
                            if event.photo == nil {
                                CareEventRow(event: event)
                            } else {
                                NavigationLink { PhotoPage(event: event) } label: { CareEventRow(event: event) }
                            }
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(event) }
                        }
                    }
                } footer: {
                    if !plant.events.isEmpty { Text("Swipe left on a mistake to delete it.") }
                }
            }
            .overlay {
                if plant.events.isEmpty {
                    ContentUnavailableView("No care logged yet", systemImage: "drop")
                }
            }
            .navigationTitle("Care History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .errorAlert("Could not delete entry", message: $errorMessage)
        }
    }

    private func delete(_ event: CareEvent) {
        Task {
            do {
                try await PlantCareActions.delete(
                    event, from: plant, settings: settings.snapshot, context: modelContext
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct PhotoPage: View {
    let event: CareEvent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let image = event.photo.flatMap(UIImage.init(data:)) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: BotanicalTheme.cardRadius, style: .continuous))
                        .accessibilityLabel("Watering photo")
                }
                if let note = event.observation { Text(note) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .navigationTitle(event.date.formatted(date: .abbreviated, time: .omitted))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CareEventRow: View {
    let event: CareEvent

    var body: some View {
        let kind = CareEventKind(rawValue: event.kind)
        HStack(spacing: 12) {
            Image(systemName: kind?.systemImage ?? "questionmark")
                .foregroundStyle(kind == .fertilizing ? BotanicalTheme.feeding : BotanicalTheme.water)
                .frame(minWidth: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(for: kind))
                    .font(.body.weight(.medium))
                Text(event.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let photo = event.photo {
                PlantPhotoView(photoData: photo, maxPixels: 256)
                    .frame(width: 44, height: 44)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func title(for kind: CareEventKind?) -> String {
        switch kind {
        case .watering: "Watered"
        case .fertilizing: "Fed"
        case .soilCheckDamp: "Still damp"
        case nil: "Care"
        }
    }
}
