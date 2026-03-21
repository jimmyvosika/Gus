import Foundation
import Testing
@testable import Gus

/// Phase E Slice 2A: versioned `model-skills.json` codec and single-writer contract.
struct ModelSkillsFileCodecTests {

    @Test func decodeCanonicalEnvelopeV1() throws {
        let json = """
        {"ratings":{"ollama:m":{"avgQuality":0.5,"coachabilityScore":0.5,"failureCount":0,"qualityScores":{},"retriesImproved":0,"retryImproveRate":0,"successCount":0,"taskTypeScores":{},"totalRetries":0,"avgCostPerToken":0}},"version":1}
        """.data(using: .utf8)!
        let map = try ModelSkillsFileCodec.decodeRatings(from: json)
        #expect(map["ollama:m"] != nil)
        #expect(map["ollama:m"]?.avgQuality == 0.5)
    }

    @Test func decodeLegacyFlatEnrichedMap() throws {
        let json = """
        {"ollama:legacy":{"successCount":2,"failureCount":1,"avgQuality":0.7,"taskTypeScores":{"plan":0.6},"qualityScores":{},"coachabilityScore":0.5,"retryImproveRate":0,"avgCostPerToken":0,"totalRetries":0,"retriesImproved":0}}
        """.data(using: .utf8)!
        let map = try ModelSkillsFileCodec.decodeRatings(from: json)
        #expect(map["ollama:legacy"]?.successCount == 2)
        #expect(abs((map["ollama:legacy"]?.taskTypeScores["plan"] ?? 0) - 0.6) < 0.001)
    }

    @Test func decodeLegacySkillRatingsEnvelope() throws {
        let json = """
        {"ratings":{"ollama:old":{"successCount":5,"failureCount":0,"avgQuality":0.9,"taskTypeScores":{"code":0.85}}}}
        """.data(using: .utf8)!
        let map = try ModelSkillsFileCodec.decodeRatings(from: json)
        #expect(map["ollama:old"]?.successCount == 5)
        #expect(abs((map["ollama:old"]?.avgQuality ?? 0) - 0.9) < 0.001)
        #expect(map["ollama:old"]?.qualityScores.isEmpty == true)
    }

    @Test func roundTripEncodeDecode() throws {
        var r = ModelLearningService.EnrichedModelRating()
        r.successCount = 3
        r.avgQuality = 0.66
        r.taskTypeScores["general"] = 0.55
        r.qualityScores["general"] = 0.7
        let data = try ModelSkillsFileCodec.encodeRatings(["gemini:flash": r])
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect((obj?["version"] as? Int) == ModelSkillsFileCodec.currentFormatVersion)
        let again = try ModelSkillsFileCodec.decodeRatings(from: data)
        #expect(again["gemini:flash"]?.successCount == 3)
        #expect(abs((again["gemini:flash"]?.avgQuality ?? 0) - 0.66) < 0.001)
    }

    @Test func modelLearningServiceNormalizesLegacyFlatOnSave() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gus-mls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("model-skills.json")
        let legacyFlat = """
        {"ollama:t":{"successCount":1,"failureCount":0,"avgQuality":0.8,"taskTypeScores":{},"qualityScores":{},"coachabilityScore":0.5,"retryImproveRate":0,"avgCostPerToken":0,"totalRetries":0,"retriesImproved":0}}
        """.data(using: .utf8)!
        try legacyFlat.write(to: url)

        let service = ModelLearningService(skillsFileURL: url)
        let qBefore = service.qualityScore(provider: .ollama, model: "t", stepType: "general")
        #expect(qBefore > 0.4)

        service.consumeOutcomeFeedback(taskID: UUID(), modelID: "ollama:t", signal: .accepted, weight: 1.0)

        let saved = try Data(contentsOf: url)
        let root = try JSONSerialization.jsonObject(with: saved) as? [String: Any]
        #expect((root?["version"] as? Int) == 1)
        #expect(root?["ratings"] != nil)
    }

    @Test func modelRouterDoesNotClobberFileWithLegacyEnvelope() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gus-mr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("model-skills.json")
        let canonical = try ModelSkillsFileCodec.encodeRatings([:])
        try canonical.write(to: url)

        let router = ModelRouter(ollamaService: OllamaService(), modelSkillsFileURL: url)
        router.learningService = nil
        router.recordOutcome(
            stepProvider: .ollama,
            stepModel: "x",
            taskType: "code",
            succeeded: true
        )

        let after = try Data(contentsOf: url)
        let root = try JSONSerialization.jsonObject(with: after) as? [String: Any]
        #expect((root?["version"] as? Int) == 1)
        #expect(root?["ratings"] != nil)
        // In-memory router state updated; disk must stay canonical envelope (not {"ratings":...} legacy-only wrapper from old saveRatings).
        #expect((root?["ratings"] as? [String: Any])?.isEmpty == true)
    }
}
