import Foundation
import Testing
@testable import Gus

/// Brain Unification: `ModelRouter` step-type skill reads use live `ModelLearningService` when set.
struct ModelRouterLearningRoutingTests {

    private func tempSkillsURL() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gus-router-learn-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("model-skills.json")
    }

    /// Push `qualityScores["code"]` above 0.8 via graded outcomes (matches `qualityScore` semantics).
    private func trainCodeSkilled(service: ModelLearningService) {
        for _ in 0..<4 {
            service.recordOutcome(
                provider: .ollama,
                model: "skilled-coder",
                stepType: "code",
                succeeded: true,
                qualityGrade: .pass
            )
        }
    }

    @Test func bestModelUsesLiveLearningServiceForSkilledBranch() {
        let learning = ModelLearningService(skillsFileURL: tempSkillsURL())
        trainCodeSkilled(service: learning)

        let ollama = OllamaService()
        let router = ModelRouter(ollamaService: ollama, modelSkillsFileURL: tempSkillsURL())
        router.learningService = learning

        let models = [
            ModelRouter.ModelOption(provider: .ollama, model: "plain", apiKey: "", tier: .local, capabilityScore: 0.95),
            ModelRouter.ModelOption(provider: .ollama, model: "skilled-coder", apiKey: "", tier: .local, capabilityScore: 0.92),
        ]
        let classification = ModelRouter.StepClassification(stepNumber: 1, type: .code, complexity: .medium)

        let picked = router.bestModelForClassification(classification: classification, from: models, personalityID: nil)
        #expect(picked?.model == "skilled-coder")
    }

    @Test func hasSkillRatingReflectsModelLearningServiceWhenAttached() {
        let learning = ModelLearningService(skillsFileURL: tempSkillsURL())
        trainCodeSkilled(service: learning)

        let router = ModelRouter(ollamaService: OllamaService(), modelSkillsFileURL: tempSkillsURL())
        router.learningService = learning

        #expect(router.hasSkillRating(for: "ollama:skilled-coder", stepType: "code"))
        #expect(!router.hasSkillRating(for: "ollama:unknown", stepType: "code"))
    }

    @Test func hasSkillRatingUpdatesWithoutFileReloadAfterInMemoryLearning() {
        let learning = ModelLearningService(skillsFileURL: tempSkillsURL())
        let router = ModelRouter(ollamaService: OllamaService(), modelSkillsFileURL: tempSkillsURL())
        router.learningService = learning

        #expect(!router.hasSkillRating(for: "ollama:late", stepType: "code"))
        for _ in 0..<4 {
            learning.recordOutcome(
                provider: .ollama,
                model: "late",
                stepType: "code",
                succeeded: true,
                qualityGrade: .pass
            )
        }
        #expect(router.hasSkillRating(for: "ollama:late", stepType: "code"))
    }

    @Test func legacySkillRatingsPathWhenLearningServiceNil() {
        let router = ModelRouter(ollamaService: OllamaService(), modelSkillsFileURL: tempSkillsURL())
        router.learningService = nil

        for _ in 0..<5 {
            router.recordOutcome(
                stepProvider: .ollama,
                stepModel: "legacy-only",
                taskType: "code",
                succeeded: true
            )
        }

        #expect(router.hasSkillRating(for: "ollama:legacy-only", stepType: "code"))

        let models = [
            ModelRouter.ModelOption(provider: .ollama, model: "other", apiKey: "", tier: .local, capabilityScore: 0.99),
            ModelRouter.ModelOption(provider: .ollama, model: "legacy-only", apiKey: "", tier: .local, capabilityScore: 0.91),
        ]
        let classification = ModelRouter.StepClassification(stepNumber: 1, type: .code, complexity: .medium)
        let picked = router.bestModelForClassification(classification: classification, from: models, personalityID: nil)
        #expect(picked?.model == "legacy-only")
    }
}
