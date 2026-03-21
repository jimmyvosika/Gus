import Foundation

/// Phase E Slice 2A: single versioned codec for `model-skills.json`.
///
/// **Ownership:** Only `ModelLearningService` may write this file in normal operation.
/// `ModelRouter` reads through this codec but does not persist incompatible schemas.
enum ModelSkillsFileCodec {
    /// On-disk `version` field for the canonical envelope.
    static let currentFormatVersion = 1

    enum CodecError: Error {
        case invalidJSONRoot
        case unsupportedFileVersion(Int)
    }

    /// Default production path: `Application Support/Gus/model-skills.json`.
    static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let gusDir = appSupport.appendingPathComponent("Gus")
        try? FileManager.default.createDirectory(at: gusDir, withIntermediateDirectories: true)
        return gusDir.appendingPathComponent("model-skills.json")
    }

    /// Canonical on-disk shape going forward: `{ "version": 1, "ratings": { "<provider>:<model>": { ... } } }`.
    private struct EnvelopeV1: Codable {
        var version: Int
        var ratings: [String: ModelLearningService.EnrichedModelRating]
    }

    /// Legacy `ModelRouter` wrapper: `{ "ratings": { ... } }` with slim `ModelRating` payloads.
    private struct LegacySkillRatingsEnvelope: Codable {
        var ratings: [String: LegacyModelRatingFields]
    }

    private struct LegacyModelRatingFields: Codable {
        var successCount: Int = 0
        var failureCount: Int = 0
        var avgQuality: Double = 0.5
        var taskTypeScores: [String: Double] = [:]
    }

    /// Decodes known legacy and canonical shapes into `ModelLearningService`’s in-memory model.
    static func decodeRatings(from data: Data) throws -> [String: ModelLearningService.EnrichedModelRating] {
        if data.isEmpty { return [:] }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CodecError.invalidJSONRoot
        }

        let decoder = JSONDecoder()

        if let version = obj["version"] as? Int {
            if version == 1 {
                return try decoder.decode(EnvelopeV1.self, from: data).ratings
            }
            // Forward-tolerant: newer envelope versions may still expose the same `ratings` object.
            if let ratingsValue = obj["ratings"],
               let ratingsData = try? JSONSerialization.data(withJSONObject: ratingsValue) {
                if let map = try? decoder.decode([String: ModelLearningService.EnrichedModelRating].self, from: ratingsData) {
                    return map
                }
            }
            throw CodecError.unsupportedFileVersion(version)
        }

        if obj["ratings"] != nil {
            let legacy = try decoder.decode(LegacySkillRatingsEnvelope.self, from: data)
            return Dictionary(uniqueKeysWithValues: legacy.ratings.map { key, legacyRating in
                (key, enriched(from: legacyRating))
            })
        }

        return try decoder.decode([String: ModelLearningService.EnrichedModelRating].self, from: data)
    }

    static func encodeRatings(_ ratings: [String: ModelLearningService.EnrichedModelRating]) throws -> Data {
        let envelope = EnvelopeV1(version: currentFormatVersion, ratings: ratings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    private static func enriched(from legacy: LegacyModelRatingFields) -> ModelLearningService.EnrichedModelRating {
        var e = ModelLearningService.EnrichedModelRating()
        e.successCount = legacy.successCount
        e.failureCount = legacy.failureCount
        e.avgQuality = legacy.avgQuality
        e.taskTypeScores = legacy.taskTypeScores
        return e
    }
}
