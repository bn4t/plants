import SwiftUI

struct ChatGPTSection: View {
    private let chat = ChatGPT.shared
    @State private var error: String?

    var body: some View {
        Section {
            if chat.connected {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.email ?? "Signed in")
                    Text("Using ChatGPT plan")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Link("Manage usage", destination: ChatGPT.usageURL)
                Button("Sign Out", role: .destructive, action: signOut)
            } else {
                Button("Continue with ChatGPT", action: signIn)
            }
            if chat.busy { ProgressView() }
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("ChatGPT")
        } footer: {
            Text(chat.connected
                 ? "ChatGPT identifies new plants and checks watering photos for problems, then updates the care plan. The photos you add for this are sent to OpenAI."
                 : "Optional. With an eligible plan, ChatGPT identifies new plants and checks watering photos for problems, then updates the care plan. Photos are sent to OpenAI only while you’re signed in. Your browser may show an HTTP warning when it returns to Plants. That’s expected.")
        }
        .disabled(chat.busy)
    }

    private func signIn() {
        Task {
            error = nil
            do { try await chat.connect() }
            catch ChatGPTBrowserError.cancelled {}
            catch { self.error = error.localizedDescription }
        }
    }

    private func signOut() {
        Task {
            error = nil
            do { try await chat.disconnect() }
            catch {
                self.error = chat.connected ? error.localizedDescription
                    : "You’re signed out on this device. To remove access completely, check connected apps in ChatGPT."
            }
        }
    }
}
