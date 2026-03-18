import Foundation
import SwiftData

enum SecretsStore {
    /// Resolve a secret by key, checking: project-specific -> system default -> KeychainHelper legacy
    static func resolve(key: String, projectID: UUID?, context: ModelContext) -> String? {
        // 1. Project-specific
        if let pid = projectID {
            let descriptor = FetchDescriptor<SecretEntry>(
                predicate: #Predicate { $0.key == key && $0.projectID == pid }
            )
            if let entry = try? context.fetch(descriptor).first {
                return loadSecretValue(for: entry.id)
            }
        }

        // 2. System default (projectID == nil)
        // Note: #Predicate with == nil on Optional UUID can be problematic in SwiftData.
        // Fetch all entries for this key and filter in memory as a safe workaround.
        let allForKey = FetchDescriptor<SecretEntry>(
            predicate: #Predicate { $0.key == key }
        )
        if let entries = try? context.fetch(allForKey),
           let systemEntry = entries.first(where: { $0.projectID == nil }) {
            return loadSecretValue(for: systemEntry.id)
        }

        // 3. KeychainHelper legacy fallback
        return resolveFromKeychain(key: key)
    }

    /// Save a secret value (stored in KeychainHelper keyed by "secret-{entryID}")
    static func saveSecretValue(for entryID: UUID, value: String) {
        let keychainKey = "secret-\(entryID.uuidString)"
        var dict = loadCredentials()
        dict[keychainKey] = value
        writeCredentials(dict)
    }

    /// Load a secret value by entry ID
    static func loadSecretValue(for entryID: UUID) -> String? {
        let keychainKey = "secret-\(entryID.uuidString)"
        return loadCredentials()[keychainKey]
    }

    /// Delete a secret value
    static func deleteSecretValue(for entryID: UUID) {
        let keychainKey = "secret-\(entryID.uuidString)"
        var dict = loadCredentials()
        dict.removeValue(forKey: keychainKey)
        writeCredentials(dict)
    }

    /// Fallback: resolve from existing KeychainHelper keys
    static func resolveFromKeychain(key: String) -> String? {
        switch key {
        case "openai-api-key": return KeychainHelper.load(key: .openaiAPIKey)
        case "gemini-api-key": return KeychainHelper.load(key: .geminiAPIKey)
        case "grok-api-key": return KeychainHelper.load(key: .grokAPIKey)
        case "claude-api-key": return KeychainHelper.load(key: .claudeAPIKey)
        default: return nil
        }
    }

    // MARK: - Private (reuse KeychainHelper's file-based storage)

    private static let credentialsURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gus")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("credentials.json")
    }()

    private static func loadCredentials() -> [String: String] {
        guard let data = try? Data(contentsOf: credentialsURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    private static func writeCredentials(_ dict: [String: String]) {
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? data.write(to: credentialsURL, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: credentialsURL.path
        )
    }
}
