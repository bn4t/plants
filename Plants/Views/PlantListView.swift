import SwiftData
import SwiftUI

private enum GardenSort: String, CaseIterable, Identifiable {
    case nextCheck
    case name
    case newest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nextCheck: "Next check"
        case .name: "Name"
        case .newest: "Recently added"
        }
    }
}

struct PlantListView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Query private var plants: [Plant]

    let namespace: Namespace.ID

    @State private var searchText = ""
    @AppStorage("gardenSort") private var sort: GardenSort = .nextCheck
    @State private var plantPendingDelete: Plant?
    @State private var errorMessage: String?

    private var visiblePlants: [Plant] {
        let filtered = searchText.isEmpty
            ? plants
            : plants.filter {
                $0.commonName.localizedCaseInsensitiveContains(searchText)
                    || $0.scientificName.localizedCaseInsensitiveContains(searchText)
            }
        switch sort {
        case .nextCheck:
            return filtered.map { ($0, settings.recommendation(for: $0).dueDate) }
                .sorted { $0.1 < $1.1 }
                .map(\.0)
        case .name:
            return filtered.sorted {
                $0.commonName.localizedStandardCompare($1.commonName) == .orderedAscending
            }
        case .newest:
            return filtered.sorted { $0.createdAt > $1.createdAt }
        }
    }

    var body: some View {
        Group {
            if plants.isEmpty {
                NoPlantsView()
            } else {
                grid
                    .searchable(text: $searchText, prompt: "Search plants")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BotanicalTheme.background)
        .navigationTitle("Garden")
        .toolbar {
            if plants.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Sort plants", systemImage: "arrow.up.arrow.down") {
                        Picker("Sort plants", selection: $sort) {
                            ForEach(GardenSort.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    .accessibilityValue(sort.title)
                }
            }
            MainToolbar()
        }
        .careToast()
        .alert("Delete this plant?", isPresented: Binding(
            get: { plantPendingDelete != nil },
            set: { if !$0 { plantPendingDelete = nil } }
        ), presenting: plantPendingDelete) { plant in
            Button("Delete", role: .destructive) { delete(plant) }
            Button("Cancel", role: .cancel) {}
        } message: { plant in
            Text("This deletes \(plant.displayName) with its photos and care history. You can’t undo it.")
        }
        .errorAlert("Could not delete plant", message: $errorMessage)
    }

    @ViewBuilder
    private var grid: some View {
        let isLargeText = dynamicTypeSize.isAccessibilitySize
        if visiblePlants.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(
                        .adaptive(minimum: isLargeText ? 280 : 150, maximum: isLargeText ? 520 : 220), spacing: 12
                    )],
                    spacing: 12
                ) {
                    ForEach(visiblePlants) { plant in
                        NavigationLink(value: plant.id) {
                            GardenPlantCard(plant: plant, recommendation: settings.recommendation(for: plant))
                        }
                        .buttonStyle(.plain)
                        .matchedTransitionSource(id: plant.id, in: namespace)
                        .contextMenu {
                            Button("Check Soil", systemImage: "hand.point.up.left") { router.check([plant.id]) }
                            Button("Log Past Care", systemImage: "calendar.badge.plus") { router.sheet = .logCare(plant.id) }
                            Button("Edit Plant", systemImage: "pencil") { router.sheet = .edit(plant.id) }
                            Button("Delete Plant", systemImage: "trash", role: .destructive) {
                                plantPendingDelete = plant
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private func delete(_ plant: Plant) {
        do {
            try PlantCareActions.delete(plant, context: modelContext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
