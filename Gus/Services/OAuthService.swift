import Foundation
import AuthenticationServices
import CryptoKit
import AppKit
import os

/// Provides the presentation anchor for ASWebAuthenticationSession on macOS.
private final class OAuthPresentationContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first { $0.isVisible } ?? NSWindow()
    }
}

/// Handles OAuth 2.0 + PKCE authentication flows for Gmail and Outlook.
@Observable
final class OAuthService: @unchecked Sendable {
    private(set) var isAuthenticating: Bool = false
    private(set) var lastError: String? = nil
    private let logger = Logger(subsystem: "com.gus", category: "OAuthService")
    /// Kept alive during auth to satisfy ASWebAuthenticationSession's weak reference
    private var presentationContext: OAuthPresentationContext?

    // MARK: - OAuth Endpoints

    private enum Gmail {
        static let authURL = "https://accounts.google.com/o/oauth2/v2/auth"
        static let tokenURL = "https://oauth2.googleapis.com/token"
        static let scopes = "https://www.googleapis.com/auth/gmail.readonly https://www.googleapis.com/auth/gmail.send https://www.googleapis.com/auth/gmail.modify"
    }

    private enum Outlook {
        static let authURL = "https://login.microsoftonline.com/common/oauth2/v2/authorize"
        static let tokenURL = "https://login.microsoftonline.com/common/oauth2/v2/token"
        static let scopes = "Mail.ReadWrite Mail.Send offline_access"
    }

    private static let callbackScheme = "gus"
    private static let redirectURI = "gus://oauth/callback"

    // MARK: - Token Response

    struct TokenResponse: Codable, Sendable {
        let accessToken: String
        let refreshToken: String?
        let expiresIn: Int
        let tokenType: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
            case tokenType = "token_type"
        }
    }

    // MARK: - PKCE

    private struct PKCEPair {
        let verifier: String
        let challenge: String

        static func generate() -> PKCEPair {
            var buffer = [UInt8](repeating: 0, count: 32)
            _ = SecRandomCopyBytes(kSecRandomDefault, buffer.count, &buffer)
            let verifier = Data(buffer).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")

            let challengeData = Data(verifier.utf8)
            let hash = SHA256.hash(data: challengeData)
            let challenge = Data(hash).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")

            return PKCEPair(verifier: verifier, challenge: challenge)
        }
    }

    // MARK: - Authenticate

    /// Start OAuth flow for the given provider. Returns token response on success.
    @MainActor
    func authenticate(provider: EmailProvider) async throws -> TokenResponse {
        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        let clientID: String
        let clientSecret: String
        let authURL: String
        let tokenURL: String
        let scopes: String

        switch provider {
        case .gmail:
            guard let id = KeychainHelper.load(key: .gmailClientID),
                  let secret = KeychainHelper.load(key: .gmailClientSecret) else {
                throw OAuthError.missingCredentials("Gmail Client ID/Secret not configured")
            }
            clientID = id
            clientSecret = secret
            authURL = Gmail.authURL
            tokenURL = Gmail.tokenURL
            scopes = Gmail.scopes
        case .outlook:
            guard let id = KeychainHelper.load(key: .outlookClientID),
                  let secret = KeychainHelper.load(key: .outlookClientSecret) else {
                throw OAuthError.missingCredentials("Outlook Client ID/Secret not configured")
            }
            clientID = id
            clientSecret = secret
            authURL = Outlook.authURL
            tokenURL = Outlook.tokenURL
            scopes = Outlook.scopes
        }

        let pkce = PKCEPair.generate()
        let state = UUID().uuidString

        var components = URLComponents(string: authURL)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]

        guard let url = components.url else {
            throw OAuthError.invalidURL
        }

        let code = try await startAuthSession(url: url, expectedState: state)
        let token = try await exchangeCode(
            code: code,
            clientID: clientID,
            clientSecret: clientSecret,
            codeVerifier: pkce.verifier,
            tokenURL: tokenURL
        )

        logger.info("OAuth authentication successful for \(provider.rawValue)")
        return token
    }

    // MARK: - Token Refresh

    /// Refresh an expired access token using the refresh token.
    func refreshToken(
        provider: EmailProvider,
        refreshToken: String
    ) async throws -> TokenResponse {
        let clientID: String
        let clientSecret: String
        let tokenURL: String

        switch provider {
        case .gmail:
            guard let id = KeychainHelper.load(key: .gmailClientID),
                  let secret = KeychainHelper.load(key: .gmailClientSecret) else {
                throw OAuthError.missingCredentials("Gmail credentials not configured")
            }
            clientID = id
            clientSecret = secret
            tokenURL = Gmail.tokenURL
        case .outlook:
            guard let id = KeychainHelper.load(key: .outlookClientID),
                  let secret = KeychainHelper.load(key: .outlookClientSecret) else {
                throw OAuthError.missingCredentials("Outlook credentials not configured")
            }
            clientID = id
            clientSecret = secret
            tokenURL = Outlook.tokenURL
        }

        var request = URLRequest(url: URL(string: tokenURL)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let body = [
            "client_id": clientID,
            "client_secret": clientSecret,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token",
        ]
        request.httpBody = body.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            logger.error("Token refresh failed: \(errorBody)")
            throw OAuthError.tokenExchangeFailed(errorBody)
        }

        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    // MARK: - Private

    @MainActor
    private func startAuthSession(url: URL, expectedState: String) async throws -> String {
        let context = OAuthPresentationContext()
        self.presentationContext = context

        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: Self.callbackScheme
            ) { [weak self] callbackURL, error in
                self?.presentationContext = nil
                if let error = error {
                    continuation.resume(throwing: OAuthError.authFailed(error.localizedDescription))
                    return
                }
                guard let callbackURL = callbackURL,
                      let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                      let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
                      let state = components.queryItems?.first(where: { $0.name == "state" })?.value,
                      state == expectedState else {
                    continuation.resume(throwing: OAuthError.invalidCallback)
                    return
                }
                continuation.resume(returning: code)
            }
            session.presentationContextProvider = context
            session.prefersEphemeralWebBrowserSession = false
            session.start()
        }
    }

    private func exchangeCode(
        code: String,
        clientID: String,
        clientSecret: String,
        codeVerifier: String,
        tokenURL: String
    ) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: tokenURL)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let body = [
            "code": code,
            "client_id": clientID,
            "client_secret": clientSecret,
            "redirect_uri": Self.redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": codeVerifier,
        ]
        request.httpBody = body.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            logger.error("Token exchange failed: \(errorBody)")
            throw OAuthError.tokenExchangeFailed(errorBody)
        }

        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }
}

// MARK: - Errors

enum OAuthError: Error, LocalizedError {
    case missingCredentials(String)
    case invalidURL
    case authFailed(String)
    case invalidCallback
    case tokenExchangeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials(let msg): "Missing credentials: \(msg)"
        case .invalidURL: "Invalid OAuth URL"
        case .authFailed(let msg): "Authentication failed: \(msg)"
        case .invalidCallback: "Invalid OAuth callback"
        case .tokenExchangeFailed(let msg): "Token exchange failed: \(msg)"
        }
    }
}
