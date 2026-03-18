import Foundation
import CryptoKit
import Network
import AppKit
import os

/// Handles OAuth 2.0 + PKCE authentication flows for Gmail and Outlook.
///
/// Starts a temporary localhost HTTP server for the OAuth callback, then opens
/// the provider's auth page in the default browser. After the user authenticates,
/// the browser redirects to `http://localhost:{port}/callback` which the server
/// captures to complete the flow.
@Observable
final class OAuthService: @unchecked Sendable {
    private(set) var isAuthenticating: Bool = false
    private(set) var lastError: String? = nil
    private let logger = Logger(subsystem: "com.gus", category: "OAuthService")
    /// Pending continuation waiting for the OAuth callback.
    private var pendingContinuation: CheckedContinuation<String, Error>?
    /// Expected state parameter for CSRF validation.
    private var expectedState: String?
    /// Temporary HTTP server that receives the OAuth callback.
    private var callbackListener: NWListener?

    // MARK: - OAuth Endpoints

    private enum Gmail {
        static let authURL = "https://accounts.google.com/o/oauth2/v2/auth"
        static let tokenURL = "https://oauth2.googleapis.com/token"
        static let scopes = "https://www.googleapis.com/auth/gmail.readonly https://www.googleapis.com/auth/gmail.send https://www.googleapis.com/auth/gmail.modify"
    }

    private enum Outlook {
        static let authURL = "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"
        static let tokenURL = "https://login.microsoftonline.com/common/oauth2/v2.0/token"
        static let scopes = "Mail.ReadWrite Mail.Send offline_access"
    }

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
        defer {
            isAuthenticating = false
            stopCallbackServer()
        }

        let clientID: String
        let clientSecret: String?  // nil for public clients (Outlook)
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
            // Outlook uses a public client (no secret required)
            guard let id = KeychainHelper.load(key: .outlookClientID) else {
                throw OAuthError.missingCredentials("Outlook Client ID not configured")
            }
            clientID = id
            clientSecret = nil
            authURL = Outlook.authURL
            tokenURL = Outlook.tokenURL
            scopes = Outlook.scopes
        }

        let pkce = PKCEPair.generate()
        let state = UUID().uuidString

        // Start temporary HTTP server for the OAuth callback
        let port = try await startCallbackServer()
        let redirectURI = "http://localhost:\(port)"
        logger.info("OAuth callback server ready on port \(port)")

        var components = URLComponents(string: authURL)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        // Google-specific: request offline access via param (Microsoft uses offline_access scope instead)
        if provider == .gmail {
            components.queryItems?.append(URLQueryItem(name: "access_type", value: "offline"))
        }
        // Microsoft-specific: explicitly request query response mode
        if provider == .outlook {
            components.queryItems?.append(URLQueryItem(name: "response_mode", value: "query"))
        }

        guard let url = components.url else {
            throw OAuthError.invalidURL
        }

        let code = try await openBrowserAndWaitForCallback(url: url, expectedState: state)
        let token = try await exchangeCode(
            code: code,
            clientID: clientID,
            clientSecret: clientSecret,
            codeVerifier: pkce.verifier,
            tokenURL: tokenURL,
            redirectURI: redirectURI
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
        let clientSecret: String?  // nil for public clients (Outlook)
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
            guard let id = KeychainHelper.load(key: .outlookClientID) else {
                throw OAuthError.missingCredentials("Outlook credentials not configured")
            }
            clientID = id
            clientSecret = nil
            tokenURL = Outlook.tokenURL
        }

        var request = URLRequest(url: URL(string: tokenURL)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var body = [
            "client_id": clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token",
        ]
        if let clientSecret {
            body["client_secret"] = clientSecret
        }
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

    // MARK: - Cancel

    /// Cancel a pending authentication (e.g. user clicks cancel in the UI).
    @MainActor
    func cancelAuthentication() {
        guard let continuation = pendingContinuation else { return }
        pendingContinuation = nil
        expectedState = nil
        stopCallbackServer()
        logger.info("OAuth authentication cancelled by user")
        continuation.resume(throwing: OAuthError.authFailed("Authentication cancelled"))
    }

    // MARK: - Callback Server

    private func startCallbackServer() async throws -> UInt16 {
        stopCallbackServer()
        let listener = try NWListener(using: .tcp, on: .any)
        self.callbackListener = listener

        // Must set connection handler before starting the listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        return try await withCheckedThrowingContinuation { cont in
            nonisolated(unsafe) var resumed = false
            listener.stateUpdateHandler = { [weak self] state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue {
                        resumed = true
                        cont.resume(returning: port)
                    }
                case .failed(let error):
                    resumed = true
                    self?.logger.error("Callback server failed to start: \(error)")
                    cont.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: .main)
        }
    }

    @MainActor
    private func openBrowserAndWaitForCallback(url: URL, expectedState: String) async throws -> String {
        logger.info("Opening OAuth in browser for \(url.host ?? "unknown")")

        // Cancel any existing pending auth
        if let existing = pendingContinuation {
            self.pendingContinuation = nil
            existing.resume(throwing: OAuthError.authFailed("Superseded by new auth request"))
        }

        self.expectedState = expectedState

        return try await withCheckedThrowingContinuation { continuation in
            self.pendingContinuation = continuation
            NSWorkspace.shared.open(url)
            logger.info("Auth URL opened — waiting for localhost callback")
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        logger.info("OAuth callback: incoming connection received")
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self,
                  let data,
                  let request = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            // Parse HTTP request line: GET /callback?code=xxx&state=yyy HTTP/1.1
            let lines = request.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                self.sendHTTPResponse(connection, status: 400, body: "Bad request")
                return
            }

            let parts = requestLine.components(separatedBy: " ")
            guard parts.count >= 2,
                  let url = URL(string: "http://localhost\(parts[1])"),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                self.sendHTTPResponse(connection, status: 400, body: "Invalid request")
                return
            }

            // Ignore favicon and other non-callback requests
            guard components.path == "/" || components.path == "/callback" else {
                self.sendHTTPResponse(connection, status: 404, body: "Not found")
                return
            }

            // Check for error response from provider
            if let errorParam = components.queryItems?.first(where: { $0.name == "error" })?.value {
                let desc = components.queryItems?.first(where: { $0.name == "error_description" })?.value?
                    .removingPercentEncoding ?? errorParam
                self.sendHTTPResponse(connection, status: 200, body: self.resultHTML(success: false, message: desc))
                Task { @MainActor in
                    guard let cont = self.pendingContinuation else { return }
                    self.pendingContinuation = nil
                    self.expectedState = nil
                    cont.resume(throwing: OAuthError.authFailed(desc))
                }
                return
            }

            // Extract code and state
            guard let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
                  let state = components.queryItems?.first(where: { $0.name == "state" })?.value else {
                self.sendHTTPResponse(connection, status: 400, body: self.resultHTML(success: false, message: "Missing parameters"))
                return
            }

            self.sendHTTPResponse(connection, status: 200, body: self.resultHTML(success: true, message: "Authentication successful"))

            Task { @MainActor in
                guard let cont = self.pendingContinuation else { return }
                self.pendingContinuation = nil

                guard state == self.expectedState else {
                    self.expectedState = nil
                    self.logger.error("OAuth state mismatch")
                    cont.resume(throwing: OAuthError.invalidCallback)
                    return
                }

                self.expectedState = nil
                self.logger.info("OAuth code received successfully")
                cont.resume(returning: code)
            }
        }
    }

    private func sendHTTPResponse(_ connection: NWConnection, status: Int, body: String) {
        let statusText = status == 200 ? "OK" : "Bad Request"
        let response = "HTTP/1.1 \(status) \(statusText)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: response.data(using: .utf8), completion: .contentProcessed({ _ in
            connection.cancel()
        }))
    }

    private func resultHTML(success: Bool, message: String) -> String {
        let icon = success ? "✅" : "❌"
        return """
        <html><body style="font-family:-apple-system,sans-serif;padding:40px;text-align:center;">
        <h2>\(icon) \(message)</h2>
        <p>You can close this tab and return to Gus.</p>
        </body></html>
        """
    }

    private func stopCallbackServer() {
        callbackListener?.cancel()
        callbackListener = nil
    }

    // MARK: - Token Exchange

    private func exchangeCode(
        code: String,
        clientID: String,
        clientSecret: String?,
        codeVerifier: String,
        tokenURL: String,
        redirectURI: String
    ) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: tokenURL)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var body = [
            "code": code,
            "client_id": clientID,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": codeVerifier,
        ]
        // Only include client_secret for confidential clients (e.g. Gmail).
        // Public clients like Outlook must NOT send it (AADSTS700025).
        if let clientSecret {
            body["client_secret"] = clientSecret
        }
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
