import SwiftData
import SwiftUI
import UIKit
import UserNotifications

private enum AddPlantStep {
    case photo
    case identifying
    case details
}

/// What ChatGPT made of the photo. Every case except `settled` shows a card above the form.
private enum PhotoCheck: Equatable {
    /// ChatGPT has not seen the photo.
    case offered
    case failed(String, Recovery)
    /// A low-confidence guess, which only counts after a yes.
    case unsure(PlantIdentification)
    /// Identified, but the person had already typed another name.
    case differentName(String)
    case settled

    enum Recovery {
        case signIn
        case manageUsage
        case anotherPhoto
        case tryAgain

        init(_ error: Error) {
            switch error {
            case let error as ChatGPTError where error.needsSignIn: self = .signIn
            case ChatGPTError.http(429): self = .manageUsage
            case ChatGPTError.response, is IdentificationError: self = .anotherPhoto
            default: self = .tryAgain
            }
        }
    }
}

private enum LastWateredChoice: String, CaseIterable, Identifiable {
    case unknown = "Not sure"
    case today = "Today"
    case anotherDate = "Choose date"

    var id: String { rawValue }
}

struct AddPlantView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Query private var existingPlants: [Plant]
    private let chat = ChatGPT.shared

    @State private var step = AddPlantStep.photo
    @State private var source: PhotoSource?
    @State private var photo: Data?
    @State private var photoCheck = PhotoCheck.settled
    /// The result the plant is saved with. Uncertain results get here only after a yes.
    @State private var identified: PlantIdentification?
    @State private var name = ""
    @State private var wateringTrigger = Plant.defaultWateringTrigger
    @State private var lastWateredChoice = LastWateredChoice.unknown
    @State private var lastWateredDate = Date.now
    @State private var isConnecting = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var firstPlant: Plant?
    @State private var showingDiscardConfirmation = false
    @FocusState private var isNameFocused: Bool

    var body: some View {
        ZStack {
            switch step {
            case .photo: photoStep
            case .identifying: identifyingStep
            case .details: detailsStep
            }
        }
        .background(BotanicalTheme.background)
        .disabled(isSaving)
        .navigationTitle("Add Plant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if step == .details {
                    Button("Back", systemImage: "chevron.backward") { step = .photo }
                        .disabled(isSaving)
                } else {
                    Button("Cancel", action: cancel)
                }
            }
            if step == .details {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(!canSave || isSaving)
                }
            }
        }
        .interactiveDismissDisabled(hasUnsavedWork)
        .onChange(of: step) {
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        .photoSource($source) { data in use(data) }
        .sheet(item: $firstPlant) { plant in
            NotificationPrimerView(plant: plant) {
                firstPlant = nil
                finish(plant)
            }
            .interactiveDismissDisabled()
        }
        .errorAlert("Could not save plant", message: $errorMessage)
        .alert("Discard this plant?", isPresented: $showingDiscardConfirmation) {
            Button("Discard Plant", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The photo and anything you typed will be lost.")
        }
    }

    // MARK: Photo

    private var photoStep: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let photo {
                    preview(photo)
                } else {
                    Image(systemName: "camera.macro")
                        .font(.system(size: 72, weight: .light))
                        .foregroundStyle(BotanicalTheme.tint)
                        .padding(.vertical, 24)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 8) {
                    Text("Take a photo of your plant")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Get the leaves in frame, in good light.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                if chat.connected { sendingNote }
                photoButtons
            }
            .frame(maxWidth: .infinity)
            .padding(16)
        }
    }

    private var sendingNote: some View {
        VStack(spacing: 0) {
            Text("Using ChatGPT plan. Your photo is sent to OpenAI to identify it.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Link(destination: ChatGPT.usageURL) {
                Text("Manage usage")
                    .fontWeight(.medium)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .font(.footnote)
    }

    private var photoButtons: some View {
        VStack(spacing: 12) {
            if PhotoSource.hasCamera {
                Button { source = .camera } label: {
                    Label("Take Photo", systemImage: "camera.fill").frame(maxWidth: .infinity)
                }
                .prominentAction()
            }
            Button { source = .library } label: {
                Label("Choose from Library", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
            }
            .secondaryAction()
            if photo != nil {
                Button { step = .details } label: { wideLabel("Keep This Photo") }
                    .secondaryAction()
            }
            Button(action: addWithoutPhoto) {
                Text("Add Without Photo")
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .fontWeight(.semibold)
    }

    // MARK: Identifying

    private var identifyingStep: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let photo { preview(photo) }
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Identifying your plant…")
                        .font(.title3.bold())
                }
                .accessibilityElement(children: .combine)
                Button(action: enterNameMyself) { wideLabel("Enter Name Myself") }
                    .secondaryAction()
            }
            .padding(16)
        }
        // Leaving this step cancels the request.
        .task { await identify() }
    }

    // MARK: Details

    private var detailsStep: some View {
        Form {
            photoSection
            photoCheckCard
            nameSection
            lastWateredSection
            Section { wateringTriggerMenu }
            if let identified { careSection(identified) }
        }
        .scrollContentBackground(.hidden)
        .onAppear {
            // While a card asks something, the keyboard would cover it.
            if name.isEmpty && photoCheck == .settled { isNameFocused = true }
        }
    }

    private var photoSection: some View {
        Section {
            VStack(spacing: 4) {
                if let photo { preview(photo) }
                PhotoMenu(title: photo == nil ? "Add Photo" : "Change Photo", source: $source)
                    .fontWeight(.medium)
                    .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private var nameSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                rowTitle("Name")
                    .accessibilityHidden(true)
                TextField("For example, Monstera", text: $name)
                    .font(.title3)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .focused($isNameFocused)
                    .accessibilityLabel("Name")
                if let species = identified?.scientificName, !species.isEmpty, species != trimmedName {
                    Text(species)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { isNameFocused = true }
        }
    }

    private var lastWateredSection: some View {
        Section {
            Picker("Last watered", selection: $lastWateredChoice) {
                ForEach(LastWateredChoice.allCases) { Text($0.rawValue).tag($0) }
            }
            if lastWateredChoice == .anotherDate {
                DatePicker("Date", selection: $lastWateredDate, in: ...Date.now, displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
            LabeledContent("First soil check", value: firstCheckText)
        }
    }

    /// A menu with its own label, because a picker row cuts off ChatGPT's longer sentences.
    private var wateringTriggerMenu: some View {
        Menu {
            Picker("Water when", selection: $wateringTrigger) {
                ForEach(wateringTriggers, id: \.self) { Text(Plant.drynessRule(in: $0)).tag($0) }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    rowTitle("Water when")
                    Text(Plant.drynessRule(in: wateringTrigger))
                        .foregroundStyle(Color.primary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Water when")
        .accessibilityValue(Plant.drynessRule(in: wateringTrigger))
    }

    private func careSection(_ plan: PlantIdentification) -> some View {
        Section {
            FactRow(title: "Light", value: LightLevel.title(for: plan.lightRequirement), systemImage: "sun.max")
            FactRow(
                title: "Feeding",
                value: plan.fertilizingIntervalDaysGrowingSeason == 0
                    ? "No reminders" : "Every \(plan.fertilizingIntervalDaysGrowingSeason) days while growing",
                systemImage: "leaf.fill", color: BotanicalTheme.feeding
            )
            FactRow(
                title: "Pet safety", value: plan.toxicityNote.isEmpty ? "Not known" : plan.toxicityNote,
                systemImage: "pawprint"
            )
        } header: {
            Text("Care guide from ChatGPT")
        } footer: {
            Text("You can change all of this later with Edit Plant.")
        }
    }

    // MARK: ChatGPT card

    @ViewBuilder
    private var photoCheckCard: some View {
        switch photoCheck {
        case .settled:
            EmptyView()
        case .offered:
            if chat.connected {
                card("Not sure what it is?", "ChatGPT can identify it. Your photo is sent to OpenAI.") {
                    Button { step = .identifying } label: { wideLabel("Identify with ChatGPT") }
                        .prominentAction()
                }
            } else {
                card("Not sure what it is?", "ChatGPT can identify it with an eligible plan.") { signIn }
            }
        case .failed(let message, let recovery):
            card(
                recovery == .signIn ? "ChatGPT needs you to sign in" : "ChatGPT couldn’t identify it",
                "\(message) You can also type the name below."
            ) { recoveryButtons(recovery) }
        case .unsure(let guess):
            card("ChatGPT isn’t sure", "Its best guess is \(guess.name). Is that right?") {
                Button { accept(guess) } label: { wideLabel("Yes") }
                    .prominentAction()
                Button(action: enterNameMyself) { wideLabel("Enter Name Myself") }
                    .secondaryAction()
            }
        case .differentName(let found):
            card("This looks like \(found)", "You typed another name. The care guide fits \(found) either way.") {
                Button {
                    name = found
                    photoCheck = .settled
                } label: { wideLabel("Use “\(found)”") }
                    .prominentAction()
                Button { photoCheck = .settled } label: { wideLabel("Keep My Name") }
                    .secondaryAction()
            }
        }
    }

    private func card(
        _ title: String, _ message: String, @ViewBuilder actions: () -> some View
    ) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    CardTitle(title)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                actions()
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var signIn: some View {
        Text("Your photo is sent to OpenAI. Your browser may show an HTTP warning when it returns to Plants. That’s expected.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        Button { Task { await connectAndIdentify() } } label: {
            if isConnecting {
                ProgressView("Signing in…").frame(maxWidth: .infinity)
            } else {
                wideLabel("Continue with ChatGPT")
            }
        }
        .prominentAction()
        .disabled(chat.busy)
    }

    @ViewBuilder
    private func recoveryButtons(_ recovery: PhotoCheck.Recovery) -> some View {
        switch recovery {
        case .signIn:
            signIn
        case .manageUsage:
            Link(destination: ChatGPT.usageURL) { wideLabel("Manage usage") }
                .prominentAction()
            Button { step = .identifying } label: { wideLabel("Try Again") }
                .secondaryAction()
        case .anotherPhoto:
            Button { step = .photo } label: { wideLabel("Choose Another Photo") }
                .prominentAction()
        case .tryAgain:
            Button { step = .identifying } label: { wideLabel("Try Again") }
                .prominentAction()
        }
    }

    // MARK: Building blocks

    private func preview(_ photo: Data) -> some View {
        PlantPhotoView(photoData: photo, cornerRadius: BotanicalTheme.cardRadius)
            .frame(height: dynamicTypeSize.isAccessibilitySize ? 160 : 240)
    }

    private func wideLabel(_ title: String) -> some View {
        Text(title)
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity)
    }

    private func rowTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(Color.secondary)
    }

    // MARK: Values

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var plan: PlantIdentification {
        identified ?? .manualFallback
    }

    private var canSave: Bool {
        if case .unsure = photoCheck { return false }
        return !trimmedName.isEmpty && !isConnecting
    }

    private var hasUnsavedWork: Bool {
        photo != nil || !trimmedName.isEmpty
    }

    private var wateringTriggers: [String] {
        let presets = [
            "Water when the soil surface is dry",
            Plant.defaultWateringTrigger,
            "Water when the soil is completely dry"
        ]
        guard let suggested = identified?.wateringTrigger, !presets.contains(suggested) else { return presets }
        return [suggested] + presets
    }

    private var lastWatered: Date? {
        switch lastWateredChoice {
        case .unknown: return nil
        case .today: return Date.now
        case .anotherDate: return lastWateredDate
        }
    }

    /// A new plant never starts late, however long ago it was watered.
    private var firstCheck: Date {
        func reminder(_ days: Int, after date: Date) -> Date {
            CareRecommendationEngine.reminderDate(
                addingDays: days, to: date, hour: settings.reminderHour, minute: settings.reminderMinute
            )
        }
        let today = reminder(0, after: .now)
        guard let lastWatered else { return today }
        return max(today, reminder(plan.seasonalWatering.interval(for: settings.season), after: lastWatered))
    }

    private var firstCheckText: String {
        Calendar.current.isDateInToday(firstCheck)
            ? "Today"
            : firstCheck.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    // MARK: Actions

    /// Only a photo chosen on the first step, which says so, goes straight to ChatGPT.
    private func use(_ data: Data) {
        photo = data
        if step == .photo {
            clearIdentification()
            photoCheck = .offered
            step = chat.connected ? .identifying : .details
        } else if identified == nil {
            photoCheck = .offered
        }
    }

    private func addWithoutPhoto() {
        photo = nil
        clearIdentification()
        photoCheck = .settled
        step = .details
    }

    private func enterNameMyself() {
        photoCheck = .settled
        step = .details
        isNameFocused = true
    }

    private func cancel() {
        if hasUnsavedWork {
            showingDiscardConfirmation = true
        } else {
            dismiss()
        }
    }

    /// Takes out what ChatGPT filled in and leaves what the person typed.
    private func clearIdentification() {
        guard let old = identified else { return }
        if trimmedName == old.name { name = "" }
        if wateringTrigger == old.wateringTrigger { wateringTrigger = Plant.defaultWateringTrigger }
        identified = nil
    }

    private func accept(_ result: PlantIdentification) {
        identified = result
        // Keep a rule that was picked by hand. ChatGPT's is in the menu too.
        if wateringTrigger == Plant.defaultWateringTrigger { wateringTrigger = result.wateringTrigger }
        if trimmedName.isEmpty || trimmedName.localizedCaseInsensitiveCompare(result.name) == .orderedSame {
            name = result.name
            photoCheck = .settled
        } else {
            photoCheck = .differentName(result.name)
        }
    }

    private func connectAndIdentify() async {
        isConnecting = true
        defer { isConnecting = false }
        do {
            try await chat.connect()
            // Someone who went back while the browser finished has not asked to send this photo.
            if step == .details { step = .identifying }
        } catch ChatGPTBrowserError.cancelled {
            return
        } catch {
            photoCheck = .failed(error.localizedDescription, .signIn)
        }
    }

    private func identify() async {
        guard let photo else { return }
        do {
            // ChatGPT handles one photo at a time, and a watering photo may still be in progress.
            while chat.busy { try await Task.sleep(for: .milliseconds(200)) }
            let json = try await chat.inspect(
                photo: photo,
                prompt: PlantIdentification.prompt(
                    hemisphere: settings.hemisphere, month: Date.now.formatted(.dateTime.month(.wide))
                ),
                schema: PlantIdentification.schema
            )
            let result = try PlantIdentification.parse(json)
            guard !Task.isCancelled, step == .identifying else { return }
            if result.confidence == .low {
                photoCheck = .unsure(result)
            } else {
                accept(result)
            }
        } catch {
            guard !Task.isCancelled, step == .identifying else { return }
            photoCheck = .failed(error.localizedDescription, PhotoCheck.Recovery(error))
        }
        step = .details
    }

    private func save() async {
        guard canSave, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        let isFirstPlant = existingPlants.isEmpty

        let plant = Plant(
            commonName: trimmedName,
            scientificName: plan.scientificName,
            photo: photo,
            wateringIntervalDays: plan.seasonalWatering.summer,
            wateringTrigger: wateringTrigger,
            fertilizingIntervalDays: plan.fertilizingIntervalDaysGrowingSeason,
            fertilizingNotes: plan.fertilizingNotes,
            lightRequirement: plan.lightRequirement,
            toxicityNote: plan.toxicityNote,
            careNote: plan.careNote,
            seasonalWatering: plan.seasonalWatering,
            nextCareCheckDate: firstCheck,
            identificationConfidence: plan.confidence.rawValue
        )
        modelContext.insert(plant)
        if let date = lastWatered {
            plant.lastWatered = date
            modelContext.insert(CareEvent(kind: .watering, date: date, plant: plant))
        }

        do {
            try modelContext.saveCareChanges()
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        await NotificationService.shared.scheduleSoilCheck(for: plant, settings: settings.snapshot)
        let status = await NotificationService.shared.authorizationStatus()
        if isFirstPlant && status == .notDetermined {
            firstPlant = plant
        } else {
            finish(plant)
        }
    }

    private func finish(_ plant: Plant) {
        let day = Calendar.current.isDateInToday(firstCheck) ? "today" : plant.nextCheckText
        router.show("\(plant.displayName) added. First soil check \(day).")
        dismiss()
    }
}

/// Explains reminders before iOS asks for permission.
private struct NotificationPrimerView: View {
    @Environment(AppSettings.self) private var settings
    let plant: Plant
    let finished: () -> Void
    @State private var isRequesting = false

    private var firstReminder: String {
        let components = NotificationService.reminderComponents(
            for: plant.nextCareCheckDate ?? .now, settings: settings.snapshot, now: .now
        )
        return (Calendar.current.date(from: components) ?? .now)
            .formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "bell.badge.fill")
                    .font(.system(size: 64))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(BotanicalTheme.tint)
                    .padding(.top, 48)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Get reminders to check \(plant.displayName)?")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("First reminder: \(firstReminder). Always check the soil before watering.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 4) {
                Button { Task { await turnOn() } } label: {
                    if isRequesting {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Turn On Reminders").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                }
                .prominentAction()
                Button(action: finished) {
                    Text("Not Now")
                        .fontWeight(.medium)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .disabled(isRequesting)
        }
        .background(BotanicalTheme.background)
    }

    private func turnOn() async {
        isRequesting = true
        if await NotificationService.shared.requestPermission() {
            await NotificationService.shared.scheduleSoilCheck(for: plant, settings: settings.snapshot)
        }
        finished()
    }
}

private extension PlantIdentification {
    var name: String {
        commonName.isEmpty ? scientificName : commonName
    }
}
