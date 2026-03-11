import Foundation
import Security
import os

final class CredentialVault: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "CredentialVault")
    private let keychainService = "com.gus.credentials"
    private let indexFileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let gusDir = appSupport.appendingPathComponent("Gus")
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
        self.indexFileURL = gusDir.appendingPathComponent("credentials-index.json")
    }

    // MARK: - Public API

    func store(service: String, account: String, password: String, url: String? = nil, label: String? = nil, notes: String? = nil) throws {
        let passwordData = password.data(using: .utf8)!

        // Delete existing if any
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: service
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        // Add new
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: service,
            kSecValueData as String: passwordData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
            kSecAttrLabel as String: label ?? "GUS: \(service)",
            kSecAttrComment as String: "Managed by GUS"
        ]

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw CredentialError.keychainError(status)
        }

        // Store metadata in index (NO password)
        var entries = loadIndex()
        entries.removeAll { $0.service == service }
        let entry = CredentialEntry(service: service, account: account, url: url, label: label, notes: notes)
        entries.append(entry)
        saveIndex(entries)

        logger.info("Stored credential for \(service)")
    }

    func retrieve(service: String) throws -> (account: String, password: String)? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess, let data = result as? Data,
              let password = String(data: data, encoding: .utf8) else {
            if status == errSecItemNotFound { return nil }
            throw CredentialError.keychainError(status)
        }

        let entries = loadIndex()
        guard let entry = entries.first(where: { $0.service == service }) else {
            return nil
        }

        recordUsage(service: service)
        logger.info("Retrieved credential for \(service)")
        return (account: entry.account, password: password)
    }

    func list() -> [CredentialEntry] {
        return loadIndex()
    }

    func delete(service: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: service
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw CredentialError.keychainError(status)
        }

        var entries = loadIndex()
        entries.removeAll { $0.service == service }
        saveIndex(entries)

        logger.info("Deleted credential for \(service)")
    }

    func recordUsage(service: String) {
        var entries = loadIndex()
        if let idx = entries.firstIndex(where: { $0.service == service }) {
            entries[idx].lastUsedAt = Date()
            saveIndex(entries)
        }
    }

    // MARK: - Index Persistence

    private func loadIndex() -> [CredentialEntry] {
        guard let data = try? Data(contentsOf: indexFileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CredentialEntry].self, from: data)) ?? []
    }

    private func saveIndex(_ entries: [CredentialEntry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: indexFileURL, options: .atomic)
    }
}

// MARK: - Errors

enum CredentialError: Error, LocalizedError {
    case keychainError(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keychainError(let status):
            return "Keychain error: \(SecCopyErrorMessageString(status, nil) as String? ?? "Unknown (\(status))")"
        }
    }
}
