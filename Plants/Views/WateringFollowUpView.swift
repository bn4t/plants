import SwiftUI

/// Shown once a watering is saved. Everything here is optional.
struct WateringFollowUpView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppSettings.self) private var settings
    private let chat = ChatGPT.shared

    let session: WateringSession
    let nextPlantName: String?
    let next: () -> Void
    let undone: () -> Void

    @State private var source: PhotoSource?
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var plant: Plant { session.plant }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                saved
                photoCheck
                feeding
            }
            .padding(16)
        }
        .safeAreaBar(edge: .bottom) {
            Button(action: next) {
                Text(nextPlantName.map { "Next: \($0)" } ?? "Done")
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .prominentAction()
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .disabled(isWorking)
        .photoSource($source) { data in
            do { try session.add(photo: data) } catch { errorMessage = error.localizedDescription }
        }
        .errorAlert("Something went wrong", message: $errorMessage)
        .onAppear { session.isOnScreen = true }
        .onDisappear { session.isOnScreen = false }
        .id(plant.id)
    }

    private var saved: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            Image(systemName: "drop.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(BotanicalTheme.water)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(plant.displayName) watered")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("Next check \(plant.nextCheckText)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo") {
                perform {
                    try await session.undo()
                    undone()
                }
            }
            .fontWeight(.semibold)
            .frame(minWidth: 44, minHeight: 44)
        }
        .contentSurface()
    }

    // MARK: Photo

    private var photoCheck: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let photo = session.photo {
                PlantPhotoView(photoData: photo)
                    .frame(height: dynamicTypeSize.isAccessibilitySize ? 160 : 220)
            }
            switch session.photoState {
            case .none: photoPrompt
            case .saved: savedPhoto
            case .checking:
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Checking for problems…")
                            .font(.headline)
                        Text("You can carry on. The result will find you.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            case .reviewed(let result, let changes): review(result, changes)
            case .failed(let message, let needsSignIn): failure(message, needsSignIn: needsSignIn)
            }
        }
        .contentSurface()
    }

    @ViewBuilder
    private var photoPrompt: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardTitle("Snap a quick photo")
            Text(chat.connected
                 ? "ChatGPT looks for problems and updates the care plan if something needs to change."
                 : "Save it to see how your plant changes. Sign in to ChatGPT to check it for problems too.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        photoButtons
        if chat.connected {
            Text("Sends the photo, plant name and care schedule to ChatGPT.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var photoButtons: some View {
        VStack(spacing: 4) {
            if PhotoSource.hasCamera {
                Button { source = .camera } label: {
                    Label("Take Photo", systemImage: "camera.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .prominentAction()
            }
            Button("Choose from Library") { source = .library }
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var savedPhoto: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Photo saved", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(BotanicalTheme.tint)
            Text("ChatGPT can check it for problems with an eligible plan. It receives the photo, plant name and care schedule. Your browser may show an HTTP warning when it returns to Plants.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            signInButton
        }
    }

    private var signInButton: some View {
        Button { perform { try await session.connectAndCheck() } } label: {
            Text("Continue with ChatGPT").fontWeight(.semibold).frame(maxWidth: .infinity)
        }
        .prominentAction()
        .disabled(chat.busy)
    }

    @ViewBuilder
    private func review(_ result: PhotoAdjustment, _ changes: WateringSession.PlanChanges?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                result.hasIssue ? "Needs attention" : "Looks healthy",
                systemImage: result.hasIssue ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
            )
            .font(.headline)
            .foregroundStyle(result.hasIssue ? BotanicalTheme.attention : BotanicalTheme.tint)
            Text(result.finding)
            if let advice = result.advice {
                Text(advice).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)

        if let changes {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                CardTitle("Care plan updated")
                if let check = changes.check { change("Next check", from: check.before, to: check.after) }
                if let feeding = changes.feeding {
                    change("Feeding", from: "every \(feeding.before) days", to: "every \(feeding.after) days")
                }
                Button("Keep My Old Plan") { perform { try await session.keepPreviousPlan() } }
                    .fontWeight(.medium)
                    .frame(minHeight: 44)
            }
        } else {
            Text("Your care plan stays the same.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func change(_ title: String, from old: String, to new: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("\(Text(old).strikethrough().foregroundStyle(.secondary))  \(Text(new).fontWeight(.semibold))")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) changed from \(old) to \(new)")
    }

    @ViewBuilder
    private func failure(_ message: String, needsSignIn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CardTitle("The photo wasn’t checked")
            Text("\(message) It’s saved in this plant’s history.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        if needsSignIn {
            signInButton
        } else {
            Button { session.checkPhoto() } label: {
                Text("Try Again").fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .secondaryAction()
            photoButtons
        }
    }

    // MARK: Feeding

    @ViewBuilder
    private var feeding: some View {
        if session.fed {
            Label("Feeding logged", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(BotanicalTheme.feeding)
                .contentSurface()
        } else if settings.recommendation(for: plant).fertilizerDue {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Feeding is due", systemImage: "leaf.fill")
                        .font(.headline)
                        .foregroundStyle(BotanicalTheme.feeding)
                    Text(plant.growthState == .active
                         ? "The soil is moist now, so this is a good time. Follow the fertilizer label."
                         : "Feed only if you see new leaves or stems. Follow the fertilizer label.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button { perform { try await session.logFeeding() } } label: {
                    Text(plant.growthState == .active ? "I Fed It" : "It’s Growing, I Fed It")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .secondaryAction()
                .tint(BotanicalTheme.feeding)
            }
            .contentSurface()
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do { try await action() } catch { errorMessage = error.localizedDescription }
        }
    }
}
