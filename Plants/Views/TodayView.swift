import SwiftData
import SwiftUI
import UIKit
import UserNotifications

struct TodayView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Query private var plants: [Plant]

    let namespace: Namespace.ID

    var body: some View {
        Group {
            if plants.isEmpty {
                NoPlantsView()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        ReminderPrompt()
                        due
                        done
                        upcoming
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BotanicalTheme.background)
        .navigationTitle("Today")
        .toolbar { MainToolbar() }
        .careToast()
    }

    // MARK: Due

    @ViewBuilder
    private var due: some View {
        let duePlants = settings.duePlants(in: plants)
        if duePlants.isEmpty {
            allCaughtUp
        } else {
            section(duePlants.count == 1 ? "1 plant to check" : "\(duePlants.count) plants to check") {
                rows(duePlants) { plant in
                    Button { router.check([plant.id]) } label: { dueRow(plant) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Plant details", systemImage: "leaf") { router.openPlant(plant.id) }
                        }
                }
                if duePlants.count > 1 {
                    Button { router.check(duePlants.map(\.id)) } label: {
                        Text("Check All \(duePlants.count)")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .prominentAction()
                    .padding(.top, 4)
                }
            }
        }
    }

    private func dueRow(_ plant: Plant) -> some View {
        let recommendation = settings.recommendation(for: plant)
        return HStack(spacing: 14) {
            PlantPhotoView(photoData: plant.photo, maxPixels: 256)
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(plant.displayName)
                    .font(.headline)
                Text(plant.soilCheckGuidance)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if recommendation.status != .today {
                    Text(recommendation.displayStatus)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BotanicalTheme.attention)
                }
                if recommendation.fertilizerDue {
                    Label("Feeding due too", systemImage: "leaf.fill")
                        .font(.subheadline)
                        .foregroundStyle(BotanicalTheme.feeding)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the soil check")
    }

    private var allCaughtUp: some View {
        let next = plants.min { settings.recommendation(for: $0).dueDate < settings.recommendation(for: $1).dueDate }
        return HStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(BotanicalTheme.tint)
            VStack(alignment: .leading, spacing: 4) {
                Text("Nothing to check today")
                    .font(.headline)
                if let next {
                    Text("Next is \(next.displayName) on \(next.nextCheckText).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentSurface()
        .accessibilityElement(children: .combine)
    }

    // MARK: Done

    @ViewBuilder
    private var done: some View {
        let donePlants = plants
            .map { plant in (plant, plant.events.filter { $0.date >= settings.today }) }
            .filter { !$0.1.isEmpty }
            .sorted { ($0.1.map(\.date).max() ?? .distantPast) > ($1.1.map(\.date).max() ?? .distantPast) }
        if !donePlants.isEmpty {
            section("Done today") {
                rows(donePlants.map(\.0)) { plant in
                    let events = donePlants.first { $0.0.id == plant.id }?.1 ?? []
                    plantLink(plant, detail: Self.summary(of: events), systemImage: "checkmark")
                }
            }
        }
    }

    private static func summary(of events: [CareEvent]) -> String {
        let kinds = Set(events.compactMap { CareEventKind(rawValue: $0.kind) })
        return switch (kinds.contains(.watering), kinds.contains(.fertilizing)) {
        case (true, true): "Watered and fed"
        case (true, false): "Watered"
        case (false, true): "Fed"
        case (false, false): "Still damp"
        }
    }

    // MARK: Upcoming

    @ViewBuilder
    private var upcoming: some View {
        let upcomingPlants = plants
            .map { ($0, settings.recommendation(for: $0)) }
            .filter { !$0.1.status.isDue }
            .sorted { $0.1.dueDate < $1.1.dueDate }
        if !upcomingPlants.isEmpty {
            section("Coming up") {
                rows(upcomingPlants.prefix(5).map(\.0)) { plant in
                    plantLink(plant, detail: settings.recommendation(for: plant).displayStatus)
                        .matchedTransitionSource(id: plant.id, in: namespace)
                }
                if upcomingPlants.count > 5 {
                    Button("See All in Garden") { router.tab = .garden }
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
    }

    // MARK: Building blocks

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func rows(_ plants: [Plant], @ViewBuilder row: @escaping (Plant) -> some View) -> some View {
        VStack(spacing: 0) {
            ForEach(plants) { plant in
                row(plant)
                if plant.id != plants.last?.id { Divider() }
            }
        }
        .padding(.horizontal, 14)
        .background(
            BotanicalTheme.surface,
            in: RoundedRectangle(cornerRadius: BotanicalTheme.cardRadius, style: .continuous)
        )
    }

    private func plantLink(_ plant: Plant, detail: String, systemImage: String? = nil) -> some View {
        NavigationLink(value: plant.id) {
            HStack(spacing: 12) {
                PlantPhotoView(photoData: plant.photo, maxPixels: 256)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(plant.displayName)
                        .font(.body.weight(.medium))
                    HStack(spacing: 4) {
                        if let systemImage { Image(systemName: systemImage) }
                        Text(detail)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
    }
}

/// Settings and Add Plant, in the same place on both tabs.
struct MainToolbar: ToolbarContent {
    @Environment(AppRouter.self) private var router

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gearshape") { router.sheet = .settings }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add plant", systemImage: "plus") { router.sheet = .addPlant }
        }
    }
}

struct NoPlantsView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        ContentUnavailableView {
            Label("Add your first plant", systemImage: "leaf")
        } description: {
            Text("Take a photo and Plants will remind you when to check its soil.")
        } actions: {
            Button { router.sheet = .addPlant } label: {
                Label("Add Plant", systemImage: "camera.fill")
            }
            .prominentAction()
        }
    }
}

/// Reminders are what brings people back, so say so when they are off.
private struct ReminderPrompt: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppSettings.self) private var settings
    @Query private var plants: [Plant]
    @AppStorage("hidesReminderPrompt") private var isHidden = false
    @State private var status: UNAuthorizationStatus?

    var body: some View {
        VStack(spacing: 0) {
            if !isHidden && (status == .denied || status == .notDetermined) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Reminders are off", systemImage: "bell.slash.fill")
                        .font(.headline)
                    Text("Turn them on to hear when a plant needs a soil check.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) { buttons }
                        VStack(alignment: .leading, spacing: 12) { buttons }
                    }
                    .fontWeight(.semibold)
                    .lineLimit(1)
                }
                .contentSurface()
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            status = await NotificationService.shared.authorizationStatus()
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Turn On", action: turnOn)
            .buttonStyle(.borderedProminent)
            .tint(BotanicalTheme.action)
        Button("Not Now") { isHidden = true }
            .frame(minHeight: 44)
    }

    private func turnOn() {
        if status == .denied {
            openURL(URL(string: UIApplication.openNotificationSettingsURLString)!)
            return
        }
        Task {
            if await NotificationService.shared.requestPermission() {
                await NotificationService.shared.rescheduleAll(for: plants, settings: settings.snapshot)
            }
            status = await NotificationService.shared.authorizationStatus()
        }
    }
}
