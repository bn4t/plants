import SwiftData
import SwiftUI

/// Records care that already happened.
struct LogCareSheet: View {
    private enum Day: String, CaseIterable, Identifiable {
        case today = "Today"
        case yesterday = "Yesterday"
        case other = "Another Day"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router

    let plant: Plant

    @State private var kind = CareEventKind.watering
    @State private var day = Day.yesterday
    @State private var otherDate = Date.now
    @State private var soilWasMoist = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("What did you do?") {
                    Picker("Care", selection: $kind) {
                        Text("Watered").tag(CareEventKind.watering)
                        Text("Fed").tag(CareEventKind.fertilizing)
                    }
                    .pickerStyle(.segmented)
                    if kind == .fertilizing {
                        Toggle("The soil was already moist", isOn: $soilWasMoist)
                    }
                }
                Section("When?") {
                    Picker("Day", selection: $day) {
                        ForEach(Day.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if day == .other {
                        DatePicker("Date", selection: $otherDate, in: ...Date.now, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                    }
                }
            }
            .navigationTitle(plant.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(isSaving || (kind == .fertilizing && !soilWasMoist))
                }
            }
            .errorAlert("Could not log care", message: $errorMessage)
        }
    }

    private var date: Date {
        let calendar = Calendar.current
        return switch day {
        case .today: .now
        case .yesterday: calendar.date(byAdding: .day, value: -1, to: .now) ?? .now
        case .other: min(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: otherDate) ?? otherDate, .now)
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        let snapshot = settings.snapshot
        do {
            let receipt = try await PlantCareActions.logCare(
                kind: kind, for: plant, date: date, soilWasMoist: soilWasMoist,
                settings: snapshot, context: modelContext
            )
            router.show(receipt.message) { [modelContext, plant] in
                try await PlantCareActions.undo(receipt, plant: plant, settings: snapshot, context: modelContext)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
