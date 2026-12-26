import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

enum ChatGPTBrowserError: LocalizedError {
    case couldNotStart
    case cancelled
    case callbackServerFailed

    var errorDescription: String? {
        switch self {
        case .couldNotStart: "Could not open ChatGPT sign-in."
        case .cancelled: "ChatGPT sign-in was cancelled."
        case .callbackServerFailed: "Could not receive the secure sign-in callback on this device."
        }
    }
}

@MainActor
final class ChatGPTBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var webSession: ASWebAuthenticationSession?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) {
            return window
        }
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first
        else {
            preconditionFailure("ChatGPT sign-in requires an active window scene")
        }
        return ASPresentationAnchor(windowScene: windowScene)
    }

    static func makeCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Secure random generation failed")
        return Data(bytes).base64URLEncodedString()
    }

    static func codeChallenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }

    func openBrowser(chatGPTState: String, build: (URL) throws -> URL) async throws -> URL {
        let callbackServer = LocalOAuthCallbackServer(chatGPTState: chatGPTState)
        defer {
            callbackServer.stop()
            webSession?.cancel()
            webSession = nil
        }

        let callbackURL = try await callbackServer.start()
        let authorizationURL = try build(callbackURL)
        let session = ASWebAuthenticationSession(
            url: authorizationURL,
            callback: .customScheme("plants")
        ) { [weak self, callbackServer] _, error in
            Task { @MainActor in self?.webSession = nil }
            if error == nil {
                callbackServer.fail(with: CancellationError())
            } else if let authError = error as? ASWebAuthenticationSessionError,
               authError.code == .canceledLogin {
                callbackServer.fail(with: ChatGPTBrowserError.cancelled)
            } else if let error {
                callbackServer.fail(with: error)
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        webSession = session
        guard session.start() else {
            throw ChatGPTBrowserError.couldNotStart
        }
        return try await callbackServer.waitForCallback()
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
