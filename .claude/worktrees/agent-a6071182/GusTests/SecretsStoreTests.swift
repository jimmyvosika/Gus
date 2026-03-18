import XCTest
@testable import Gus

final class SecretsStoreTests: XCTestCase {
    func testSecretEntryDefaults() {
        let entry = SecretEntry(key: "MY_API_KEY")
        XCTAssertEqual(entry.key, "MY_API_KEY")
        XCTAssertNil(entry.projectID)
    }

    func testSecretEntryWithProject() {
        let pid = UUID()
        let entry = SecretEntry(key: "DB_URL", projectID: pid)
        XCTAssertEqual(entry.key, "DB_URL")
        XCTAssertEqual(entry.projectID, pid)
    }

    func testSecretsStoreResolvesFallback() {
        // SecretsStore.resolve should check project -> system -> KeychainHelper
        // Without SwiftData context, just test the KeychainHelper fallback path
        let value = SecretsStore.resolveFromKeychain(key: "openai-api-key")
        // Returns nil or a string -- just verify no crash
        _ = value
    }
}
