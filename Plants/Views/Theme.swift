import SwiftUI

/// Each color means one thing everywhere: `tint` for actions, `water` for watering,
/// `feeding` for feeding and `attention` for anything due.
enum BotanicalTheme {
    static let tint = Color.accentColor
    /// Fills behind white labels. The dark-mode accent and water colors are too light for white text.
    static let action = Color("ActionColor")
    static let waterFill = Color("WaterFillColor")
    static let water = Color("WaterColor")
    static let feeding = Color("FeedingColor")
    static let attention = Color("AttentionColor")
    static let background = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)

    static let cardRadius: CGFloat = 20
    static let photoRadius: CGFloat = 12
}

extension View {
    /// The one card style in the app.
    func contentSurface(padding: CGFloat = 16) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(
                BotanicalTheme.surface,
                in: RoundedRectangle(cornerRadius: BotanicalTheme.cardRadius, style: .continuous)
            )
    }

    /// The main button on a screen.
    func prominentAction(_ fill: Color = BotanicalTheme.action) -> some View {
        buttonStyle(.glassProminent)
            .tint(fill)
            .controlSize(.large)
    }

    func secondaryAction() -> some View {
        buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
    }

    func errorAlert(_ title: String, message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

struct CardTitle: View {
    private let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }
}

struct FactRow: View {
    let title: String
    let value: String
    let systemImage: String
    var color = BotanicalTheme.tint

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .frame(minWidth: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(value)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// When the next soil check is due, in the same words and colors on every screen.
struct CareStatusLabel: View {
    let recommendation: CareRecommendation

    var body: some View {
        Label(
            recommendation.displayStatus,
            systemImage: recommendation.status.isDue ? "exclamationmark.circle.fill" : "calendar"
        )
        .foregroundStyle(recommendation.status.isDue ? BotanicalTheme.attention : .secondary)
    }
}
