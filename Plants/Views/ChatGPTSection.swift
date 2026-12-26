import SwiftUI

struct ChatGPTSection: View {
    private let chat = ChatGPT.shared
    @State private var error: String?

    var body: some View {
        Section {
            if chat.connected {
                Label(chat.email ?? "ChatGPT connected", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(BotanicalTheme.tint)
                if let name = chat.modelName { LabeledContent("Last model", value: name) }
                Link("Manage usage", destination: ChatGPT.usageURL)
                Button("Reconnect ChatGPT") { signIn() }
                Button("Disconnect ChatGPT", role: .destructive) {
                    Task {
                        error = nil
                        do { try await chat.disconnect() }
                        catch {
                            self.error = chat.connected ? error.localizedDescription
                                : "Signed out locally. Check connected apps in ChatGPT to revoke access."
                        }
                    }
                }
            } else {
                Button("Continue with ChatGPT") { signIn() }
                    .foregroundStyle(.primary)
            }
            if chat.busy { ProgressView() }
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("ChatGPT")
        } footer: {
            Text(chat.connected
                 ? "Using ChatGPT plan for plant identification and watering photos. Check your usage in ChatGPT."
                 : "Use an eligible ChatGPT plan to identify new plants and review watering photos. Sign-in is optional. The browser returns to this device at 127.0.0.1 and may show an HTTP warning.")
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
}
