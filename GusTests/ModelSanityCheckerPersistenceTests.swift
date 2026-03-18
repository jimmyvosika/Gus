import XCTest
import Foundation
@testable import Gus

final class ModelSanityCheckerPersistenceTests: XCTestCase {

    // Proves the existing bug: ISO8601 dates can't be decoded with the default decoder.
    func testDefaultDecoderFailsOnIso8601Dates() throws {
        let report = ModelSanityReport(
            modelId: "gemma3:12b",
            timestamp: Date(),
            passed: true, score: 3, total: 3,
            quickPassOnly: true, results: [],
            isQuarantined: false, forceEnabled: false
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(["gemma3:12b": report])

        let buggyDecoder = JSONDecoder() // no dateDecodingStrategy set — this is the bug
        let result = try? buggyDecoder.decode([String: ModelSanityReport].self, from: data)
        XCTAssertNil(result, "Default decoder cannot parse ISO8601 date strings — this proves the persistence bug")
    }

    // Proves the fix works: matching decoder strategy round-trips correctly.
    func testMatchingDecoderRestoresReport() throws {
        let report = ModelSanityReport(
            modelId: "gemma3:12b",
            timestamp: Date(),
            passed: true, score: 3, total: 3,
            quickPassOnly: true, results: [],
            isQuarantined: false, forceEnabled: false
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(["gemma3:12b": report])

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601 // the fix
        let decoded = try decoder.decode([String: ModelSanityReport].self, from: data)

        XCTAssertEqual(decoded["gemma3:12b"]?.modelId, "gemma3:12b")
        XCTAssertEqual(decoded["gemma3:12b"]?.passed, true)
        XCTAssertEqual(decoded["gemma3:12b"]?.score, 3)
        XCTAssertEqual(decoded["gemma3:12b"]?.isQuarantined, false)
    }
}
