import SwiftData
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings
    @Query(sort: \Plant.createdAt) private var plants: [Plant]

    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var message: (title: String, text: String)?
    @State private var reminderRescheduleTask: Task<Void, Never>?
    @State private var showingDeleteConfirmation = false

    var body: some View {
        Form {
            remindersSection
            environmentSection
            appearanceSection
            ChatGPTSection()
            dataSection
            aboutSection
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                .fontWeight(.semibold)
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            let previous = notificationStatus
            await refreshNotificationStatus()
            if previous == .denied && remindersEnabled {
                scheduleReminderReschedule()
            }
        }
        .alert(message?.title ?? "Something Went Wrong", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message?.text ?? "")
        }
        .alert("Delete all local plant data?", isPresented: $showingDeleteConfirmation) {
            Button("Delete", role: .destructive, action: deleteAllPlantData)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes every plant, photo, and care-history entry from this device. Your ChatGPT sign-in is kept.")
        }
    }

    private var remindersSection: some View {
        Section("Reminders") {
            HStack {
                Label("Notifications", systemImage: notificationSymbol)
                Spacer()
                Text(notificationStatusText)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            DatePicker(
                "Reminder time",
                selection: reminderTimeBinding,
                displayedComponents: .hourAndMinute
            )

            switch notificationStatus {
            case .notDetermined:
                Button {
                    Task {
                        _ = await NotificationService.shared.requestPermission()
                        await refreshNotificationStatus()
                        await rescheduleAll()
                    }
                } label: {
                    Label("Enable Reminders", systemImage: "bell.badge.fill")
                }
            case .denied:
                Button(action: openSystemSettings) {
                    Label("Open iOS Settings", systemImage: "gear")
                }
            case .authorized, .provisional, .ephemeral:
                Button {
                    Task {
                        do {
                            try await NotificationService.shared.scheduleTestNotification()
                            message = (
                                title: "Test Reminder Scheduled",
                                text: "A test soil-check reminder will arrive in five seconds."
                            )
                        } catch {
                            message = (
                                title: "Something Went Wrong",
                                text: error.localizedDescription
                            )
                        }
                    }
                } label: {
                    Label("Send Test Reminder", systemImage: "bell.and.waves.left.and.right")
                }
            @unknown default:
                EmptyView()
            }
        }
    }

    private var environmentSection: some View {
        Section {
            Picker("Hemisphere", selection: hemisphereBinding) {
                ForEach(Hemisphere.allCases, id: \.self) { hemisphere in
                    Text(hemisphere.displayName).tag(hemisphere)
                }
            }

            SeasonStrip(
                current: settings.season,
                intervals: nil
            )
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

            Label(
                settings.season.indoorNote,
                systemImage: "info.circle"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        } header: {
            Text("Season")
        } footer: {
            Text("Season sets the initial species baseline only. Logged watering cycles and damp-soil checks adapt timing to your actual room, pot, and potting mix.")
        }
    }

    private var appearanceSection: some View {
        Section("Appearance and accessibility") {
            Picker("Appearance", selection: appearanceBinding) {
                ForEach(AppAppearance.allCases) { appearance in
                    Text(appearance.title).tag(appearance)
                }
            }
            Toggle(isOn: hapticsBinding) {
                Label("Success haptics", systemImage: "hand.tap")
            }
        }
    }

    private var dataSection: some View {
        Section("Data recovery") {
            Button {
                Task {
                    await refreshNotificationStatus()
                    guard remindersEnabled else {
                        message = ("Reminders Off", "Enable reminders before rebuilding them.")
                        return
                    }
                    if await rescheduleAll() {
                        message = (
                            title: "Reminders Rebuilt",
                            text: "Soil-check reminders were rebuilt from your saved care plans."
                        )
                    } else {
                        message = ("Rebuild Incomplete", "Some reminders could not be scheduled. Try again.")
                    }
                }
            } label: {
                Label("Rebuild Reminders", systemImage: "arrow.clockwise")
            }

            Button(role: .destructive) {
                showingDeleteConfirmation = true
            } label: {
                Label("Delete All Plant Data", systemImage: "trash")
            }
            .disabled(plants.isEmpty)
        }
    }

    private var aboutSection: some View {
        Section("About care guidance") {
            Label("Always check the potting mix before watering.", systemImage: "drop.degreesign")
            Label("Feed only during active growth and when the potting mix is moist. Follow the product label for dosage.", systemImage: "leaf.fill")
            Label("Verify toxicity guidance with a veterinarian if a pet may have eaten a plant.", systemImage: "cross.case")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var hemisphereBinding: Binding<Hemisphere> {
        Binding(get: { settings.hemisphere }, set: { hemisphere in
            let previous = settings.hemisphere
            guard hemisphere != previous else { return }
            settings.hemisphere = hemisphere
            do {
                for plant in plants { plant.updateEstimatedCheck(settings: settings.snapshot) }
                try modelContext.saveCareChanges()
                scheduleReminderReschedule()
            } catch {
                settings.hemisphere = previous
                message = ("Could not update care plans", error.localizedDescription)
            }
        })
    }

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(get: { settings.appearance }, set: { settings.appearance = $0 })
    }

    private var hapticsBinding: Binding<Bool> {
        Binding(get: { settings.hapticsEnabled }, set: { settings.hapticsEnabled = $0 })
    }

    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: settings.reminderHour,
                    minute: settings.reminderMinute,
                    second: 0,
                    of: Date.now
                ) ?? Date.now
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                settings.reminderHour = components.hour ?? 9
                settings.reminderMinute = components.minute ?? 0
                scheduleReminderReschedule()
            }
        )
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .notDetermined: "Not set"
        case .denied: "Off"
        case .authorized, .provisional, .ephemeral: "On"
        @unknown default: "Unknown"
        }
    }

    private var notificationSymbol: String {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: "bell.badge.fill"
        case .denied: "bell.slash.fill"
        default: "bell"
        }
    }

    private func refreshNotificationStatus() async {
        notificationStatus = await NotificationService.shared.authorizationStatus()
    }

    private var remindersEnabled: Bool {
        [.authorized, .provisional, .ephemeral].contains(notificationStatus)
    }

    @discardableResult
    private func rescheduleAll() async -> Bool {
        await NotificationService.shared.rescheduleAll(
            for: plants,
            settings: settings.snapshot
        )
    }

    private func scheduleReminderReschedule() {
        reminderRescheduleTask?.cancel()
        reminderRescheduleTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await rescheduleAll()
        }
    }

    private func deleteAllPlantData() {
        do {
            for plant in plants { modelContext.delete(plant) }
            try modelContext.saveCareChanges()
            reminderRescheduleTask?.cancel()
            NotificationService.shared.cancelAllNotifications()
            message = (
                title: "Plant Data Deleted",
                text: "All local plant data was deleted."
            )
        } catch {
            message = (
                title: "Something Went Wrong",
                text: error.localizedDescription
            )
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
