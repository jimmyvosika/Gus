import Foundation

/// Stores WhatsApp credentials in ~/.gus/credentials.json (0600 permissions).
/// Uses file-based storage instead of macOS Keychain to avoid repeated password prompts
/// during development (each rebuild changes the code signature, invalidating Keychain ACLs).
/// Same pattern as the existing ~/.gus/api-token file.
enum KeychainHelper {

    private static let credentialsURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gus")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("credentials.json")
    }()

    enum Key: String {
        case accessToken = "whatsapp-access-token"
        case phoneNumberID = "whatsapp-phone-number-id"
        case verifyToken = "whatsapp-verify-token"
        case recipientNumber = "whatsapp-recipient-number"
        case claudeAPIKey = "claude-api-key"
        case openaiAPIKey = "openai-api-key"
        case geminiAPIKey = "gemini-api-key"
        case grokAPIKey = "grok-api-key"
        case allowedSenders = "whatsapp-allowed-senders"
        case gmailClientID = "gmail-client-id"
        case gmailClientSecret = "gmail-client-secret"
        case outlookClientID = "outlook-client-id"
        case outlookClientSecret = "outlook-client-secret"
        case emailEscalationRecipient = "email-escalation-recipient"
        case overnightStartHour = "overnight-start-hour"
        case overnightEndHour = "overnight-end-hour"
    }

    // MARK: - Public API

    /// Save a credential. Returns true on success.
    @discardableResult
    static func save(key: Key, value: String) -> Bool {
        var dict = loadAll()
        dict[key.rawValue] = value
        return writeAll(dict)
    }

    /// Load a credential by key.
    static func load(key: Key) -> String? {
        loadAll()[key.rawValue]
    }

    /// Delete a credential by key.
    static func delete(key: Key) {
        var dict = loadAll()
        dict.removeValue(forKey: key.rawValue)
        _ = writeAll(dict)
    }

    /// Whether all required WhatsApp credentials are configured.
    static var isConfigured: Bool {
        load(key: .accessToken) != nil &&
        load(key: .phoneNumberID) != nil &&
        load(key: .recipientNumber) != nil
    }

    /// Whether a Claude API key is stored.
    static var hasClaudeAPIKey: Bool {
        load(key: .claudeAPIKey) != nil
    }

    /// Parses the comma-separated allowed sender numbers into a set of trimmed strings.
    /// Returns an empty set if the key is not set or the value is empty.
    /// Empty set = allow all (no filtering).
    static var allowedSenderNumbers: Set<String> {
        guard let raw = load(key: .allowedSenders), !raw.isEmpty else { return [] }
        return Set(raw.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "+")) }
            .filter { !$0.isEmpty })
    }

    // MARK: - File Storage (~/.gus/credentials.json, 0600 perms)

    private static func loadAll() -> [String: String] {
        guard let data = try? Data(contentsOf: credentialsURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    private static func writeAll(_ dict: [String: String]) -> Bool {
        guard let data = try? JSONEncoder().encode(dict) else { return false }
        do {
            try data.write(to: credentialsURL, options: .atomic)
            // Owner-only read/write (0600)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: credentialsURL.path
            )
            return true
        } catch {
            print("[KeychainHelper] File write failed: \(error)")
            return false
        }
    }
}
