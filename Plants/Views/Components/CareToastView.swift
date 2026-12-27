import SwiftUI
import UIKit

extension View {
    /// Shows the latest care confirmation above the bottom edge.
    func careToast() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { CareToastView() }
    }
}

struct CareToastView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppRouter.self) private var router
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            if let toast = router.toast {
                surface(toast)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 20 : 8))
                        guard !Task.isCancelled else { return }
                        router.dismissToast(toast.id)
                    }
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: router.toast?.id)
        .errorAlert("Could not undo", message: $errorMessage)
    }

    @ViewBuilder
    private func surface(_ toast: CareToast) -> some View {
        let shape = RoundedRectangle(cornerRadius: BotanicalTheme.cardRadius, style: .continuous)
        if reduceTransparency {
            content(toast)
                .background(BotanicalTheme.surface, in: shape)
                .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        } else {
            content(toast).glassEffect(.regular.tint(BotanicalTheme.surface.opacity(0.85)), in: shape)
        }
    }

    private func content(_ toast: CareToast) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Image(systemName: toast.needsAttention ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.needsAttention ? BotanicalTheme.attention : BotanicalTheme.tint)
                .accessibilityHidden(true)
            Text(toast.message)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let undo = toast.undo {
                Button("Undo") {
                    Task {
                        do {
                            try await undo()
                            router.dismissToast(toast.id)
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
    }
}
