import Foundation
import Testing
@testable import Gus

/// Bounded slice: `FallbackChainExecutor` may run a coachability-gated second quality retry (`-retry2`)
/// when `ModelLearningService.shouldRetryBeforeEscalating` is true. Full executor flow is not unit-tested here
/// (no injectable LLM/grade seam); this file locks the **learning gate** and the **documented retry cap**.
struct CoachabilityRetryAlignmentTests {

    private func tempSkillsURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gus-coach-retry-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("model-skills.json")
    }

    @Test func fallbackChainDocumentsTwoStructuredQualityRetriesMax() {
        #expect(FallbackChainExecutor.maxStructuredQualityRetriesPerEntry == 2)
    }

    @Test func shouldRetryBeforeEscalating_falseForColdModel() {
        let learning = ModelLearningService(skillsFileURL: tempSkillsURL())
        #expect(!learning.shouldRetryBeforeEscalating(provider: .openai, model: "gpt-cold"))
        #expect(learning.coachabilityScore(provider: .openai, model: "gpt-cold") == 0.5)
    }

    @Test func shouldRetryBeforeEscalating_trueAfterHistoryOfImprovingRetries() {
        let learning = ModelLearningService(skillsFileURL: tempSkillsURL())
        // EMA: after one improved retry coachability is 0.6 — threshold is strict `> 0.6`; need a second tick.
        for _ in 0..<2 {
            learning.recordOutcome(
                provider: .openai,
                model: "gpt-coachable",
                stepType: "simple",
                succeeded: true,
                qualityGrade: .pass,
                didRetry: true,
                retryImproved: true
            )
        }
        #expect(learning.shouldRetryBeforeEscalating(provider: .openai, model: "gpt-coachable"))
    }

    @Test func shouldRetryBeforeEscalating_staysFalseWhenRetriesRarelyHelp() {
        let learning = ModelLearningService(skillsFileURL: tempSkillsURL())
        for _ in 0..<8 {
            learning.recordOutcome(
                provider: .openai,
                model: "gpt-stubborn",
                stepType: "simple",
                succeeded: false,
                qualityGrade: .fail,
                didRetry: true,
                retryImproved: false
            )
        }
        #expect(!learning.shouldRetryBeforeEscalating(provider: .openai, model: "gpt-stubborn"))
        #expect(learning.coachabilityScore(provider: .openai, model: "gpt-stubborn") < 0.6)
    }

    @Test func recordOutcome_didRetry_updatesCoachabilityDownWhenRetryDidNotImprove() {
        let learning = ModelLearningService(skillsFileURL: tempSkillsURL())
        learning.recordOutcome(
            provider: .ollama,
            model: "local-model",
            stepType: "code",
            succeeded: false,
            qualityGrade: .fail,
            didRetry: true,
            retryImproved: false
        )
        // coachabilityScore EMA: 0.8 * 0.5 + 0.2 * 0
        #expect(learning.coachabilityScore(provider: .ollama, model: "local-model") == 0.4)
    }
}
