import SwiftData
import SwiftUI
import UIKit

struct AppShellView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Query private var plants: [Plant]
    @Namespace private var plantTransition

    var body: some View {
        @Bindable var router = router

        TabView(selection: $router.tab) {
            Tab("Today", systemImage: "checkmark.circle", value: .today) {
                NavigationStack(path: $router.todayPath) {
                    TodayView(namespace: plantTransition)
                        .navigationDestination(for: UUID.self, destination: plantPage)
                }
            }

            Tab("Garden", systemImage: "leaf", value: .garden) {
                NavigationStack(path: $router.gardenPath) {
                    PlantListView(namespace: plantTransition)
                        .navigationDestination(for: UUID.self, destination: plantPage)
                }
            }
        }
        .sheet(item: $router.sheet, onDismiss: router.sheetDismissed, content: sheet)
        .onChange(of: scenePhase) {
            if scenePhase == .active { settings.today = Calendar.current.startOfDay(for: .now) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            settings.today = Calendar.current.startOfDay(for: .now)
        }
    }

    @ViewBuilder
    private func sheet(_ sheet: AppSheet) -> some View {
        switch sheet {
        case .addPlant: NavigationStack { AddPlantView() }
        case .settings: NavigationStack { SettingsView() }
        case .check(let session): CareCheckSheet(session: session)
        case .logCare(let id): withPlant(id) { LogCareSheet(plant: $0) }
        case .edit(let id): withPlant(id) { PlantEditorSheet(plant: $0) }
        case .history(let id): withPlant(id) { PlantHistorySheet(plant: $0) }
        }
    }

    @ViewBuilder
    private func plantPage(_ id: UUID) -> some View {
        withPlant(id) { plant in
            if reduceMotion {
                PlantDetailView(plant: plant)
            } else {
                PlantDetailView(plant: plant)
                    .navigationTransition(.zoom(sourceID: id, in: plantTransition))
            }
        }
        .toolbar(.hidden, for: .tabBar)
    }

    @ViewBuilder
    private func withPlant(_ id: UUID, @ViewBuilder content: (Plant) -> some View) -> some View {
        if let plant = plants.first(where: { $0.id == id }) {
            content(plant)
        } else {
            ContentUnavailableView(
                "Plant not found",
                systemImage: "leaf",
                description: Text("It may have been removed.")
            )
        }
    }
}
