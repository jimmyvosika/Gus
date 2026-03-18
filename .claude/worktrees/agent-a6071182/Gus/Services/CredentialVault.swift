import Foundation
import Security
import os

final class CredentialVault: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "CredentialVault")
    private let keychainServicePrefix = "com.gus.credentials"
    private let indexFileURL: URL
    private let lock = NSLock()

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let gusDir = appSupport.appendingPathComponent("Gus")
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
        self.indexFileURL = gusDir.appendingPathComponent("credentials-index.json")
    }

    /// Per-service Keychain service key — makes items individually addressable in Keychain Access.app
    private func keychainServiceKey(for service: String) -> String {
        "\(keychainServicePrefix).\(service)"
    }

    // MARK: - Public API

    func store(service: String, account: String, password: String, url: String? = nil, label: String? = nil, notes: String? = nil) throws {
        let passwordData = password.data(using: .utf8)!
        let svcKey = keychainServiceKey(for: service)

        // Delete existing if any
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svcKey,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        // Add new — kSecAttrService is per-domain, kSecAttrAccount is the real username
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svcKey,
            kSecAttrAccount as String: account,
            kSecValueData as String: passwordData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
            kSecAttrSynchronizable as String: kCFBooleanFalse!,
            kSecAttrLabel as String: label ?? "GUS: \(service) (\(account))",
            kSecAttrComment as String: "Managed by GUS"
        ]

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw CredentialError.keychainError(status)
        }

        // Store metadata in index (NO password)
        lock.lock()
        defer { lock.unlock() }
        var entries = loadIndex()
        entries.removeAll { $0.service == service }
        let entry = CredentialEntry(service: service, account: account, url: url, label: label, notes: notes)
        entries.append(entry)
        saveIndex(entries)

        logger.info("Stored credential for \(service)")
    }

    func retrieve(service: String) throws -> (account: String, password: String)? {
        // Get account from index first
        let entry: CredentialEntry? = lock.withLock {
            loadIndex().first(where: { $0.service == service })
        }
        guard let entry else { return nil }

        let svcKey = keychainServiceKey(for: service)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svcKey,
            kSecAttrAccount as String: entry.account,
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

        recordUsage(service: service)
        logger.info("Retrieved credential for \(service)")
        return (account: entry.account, password: password)
    }

    func list() -> [CredentialEntry] {
        return loadIndex()
    }

    func delete(service: String) throws {
        let svcKey = keychainServiceKey(for: service)

        // Get account to build correct query
        let account: String? = lock.withLock {
            loadIndex().first(where: { $0.service == service })?.account
        }

        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svcKey
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }

        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw CredentialError.keychainError(status)
        }

        lock.lock()
        defer { lock.unlock() }
        var entries = loadIndex()
        entries.removeAll { $0.service == service }
        saveIndex(entries)

        logger.info("Deleted credential for \(service)")
    }

    func recordUsage(service: String) {
        lock.lock()
        defer { lock.unlock() }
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
