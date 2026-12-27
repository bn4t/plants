import SwiftData
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings
    @Query(sort: \Plant.createdAt) private var plants: [Plant]

    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var message: (title: String, text: String)?
    @State private var reminderRescheduleTask: Task<Void, Never>?
    @State private var showingDeleteConfirmation = false

    var body: some View {
        Form {
            remindersSection
            ChatGPTSection()
            generalSection
            dataSection
            Section {
                NavigationLink("Care and Pet Safety") { CareNotesView() }
            }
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
        .alert("Delete all plants?", isPresented: $showingDeleteConfirmation) {
            Button("Delete", role: .destructive, action: deleteAllPlants)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes every plant, photo, and care-history entry from this device. Your ChatGPT sign-in is kept.")
        }
    }

    private var remindersSection: some View {
        Section("Reminders") {
            switch notificationStatus {
            case .authorized, .provisional, .ephemeral:
                DatePicker("Remind me at", selection: reminderTimeBinding, displayedComponents: .hourAndMinute)
                Button("Send Test Reminder") { Task { await sendTestReminder() } }
            case .notDetermined:
                Button("Turn On Reminders") { Task { await turnOnReminders() } }
            case .denied:
                Label("Off in iOS Settings", systemImage: "bell.slash.fill")
                Button("Open Notification Settings") {
                    openURL(URL(string: UIApplication.openNotificationSettingsURLString)!)
                }
            default:
                EmptyView()
            }
        }
    }

    private var generalSection: some View {
        Section {
            Picker("Appearance", selection: appearanceBinding) {
                ForEach(AppAppearance.allCases) { appearance in
                    Text(appearance.title).tag(appearance)
                }
            }
            Toggle("Vibrate after saving care", isOn: hapticsBinding)
            Picker("Hemisphere", selection: hemisphereBinding) {
                ForEach(Hemisphere.allCases, id: \.self) { hemisphere in
                    Text(hemisphere.displayName).tag(hemisphere)
                }
            }
        } header: {
            Text("General")
        } footer: {
            Text("Hemisphere sets the season. Now: \(settings.season.displayName).")
        }
    }

    private var dataSection: some View {
        Section("Data") {
            Button("Delete All Plants", role: .destructive) { showingDeleteConfirmation = true }
                .disabled(plants.isEmpty)
        }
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

    private var remindersEnabled: Bool {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    private func refreshNotificationStatus() async {
        notificationStatus = await NotificationService.shared.authorizationStatus()
    }

    private func turnOnReminders() async {
        _ = await NotificationService.shared.requestPermission()
        await refreshNotificationStatus()
        await rescheduleAll()
    }

    private func sendTestReminder() async {
        do {
            try await NotificationService.shared.scheduleTestNotification()
            message = ("Test Reminder Scheduled", "A test soil-check reminder will arrive in five seconds.")
        } catch {
            message = ("Something Went Wrong", error.localizedDescription)
        }
    }

    private func rescheduleAll() async {
        await NotificationService.shared.rescheduleAll(for: plants, settings: settings.snapshot)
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

    private func deleteAllPlants() {
        do {
            for plant in plants { modelContext.delete(plant) }
            try modelContext.saveCareChanges()
            reminderRescheduleTask?.cancel()
            NotificationService.shared.cancelAllNotifications()
            message = ("All Plants Deleted", "Every plant, photo, and care-history entry was removed from this device.")
        } catch {
            message = ("Something Went Wrong", error.localizedDescription)
        }
    }
}

private struct CareNotesView: View {
    var body: some View {
        Form {
            Label("Always check the potting mix before watering.", systemImage: "drop.degreesign")
            Label("Feed only during active growth and when the potting mix is moist. Follow the product label for dosage.", systemImage: "leaf.fill")
            Label("Verify toxicity guidance with a veterinarian if a pet may have eaten a plant.", systemImage: "cross.case")
        }
        .navigationTitle("Care and Pet Safety")
        .navigationBarTitleDisplayMode(.inline)
    }
}
