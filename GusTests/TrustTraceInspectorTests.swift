import Foundation
import Testing
@testable import Gus

/// Trust / trace UX: DecisionRecord inspector formatting and merge preservation.
struct TrustTraceInspectorTests {

    @Test func confidenceSourceTitle_mapsCanonicalSources() {
        #expect(DecisionRecordInspectorFormatting.confidenceSourceTitle(DecisionRecord.confidenceSourceSchedulerRank)
            .contains("Scheduler"))
        #expect(DecisionRecordInspectorFormatting.confidenceSourceTitle(DecisionRecord.confidenceSourceModel)
            .contains("Model"))
        #expect(DecisionRecordInspectorFormatting.confidenceSourceTitle(DecisionRecord.confidenceSourceVerifier)
            .contains("Verifier"))
        #expect(DecisionRecordInspectorFormatting.confidenceSourceTitle(DecisionRecord.confidenceSourceHeuristic)
            .contains("Heuristic"))
        #expect(DecisionRecordInspectorFormatting.confidenceSourceTitle(DecisionRecord.confidenceSourcePolicy)
            .contains("Policy"))
        #expect(DecisionRecordInspectorFormatting.confidenceSourceTitle(DecisionRecord.confidenceSourceRefinementEvaluator)
            .contains("Refinement"))
    }

    @Test func confidenceSourceExplanation_schedulerRankClarifiesNotModelProbability() {
        let text = DecisionRecordInspectorFormatting.confidenceSourceExplanation(DecisionRecord.confidenceSourceSchedulerRank)
        #expect(text.lowercased().contains("not"))
        #expect(text.lowercased().contains("probability") || text.lowercased().contains("llm"))
    }

    @Test func confidenceSource_unknownRawStillExplains() {
        let title = DecisionRecordInspectorFormatting.confidenceSourceTitle("custom-source")
        #expect(!title.isEmpty)
        let expl = DecisionRecordInspectorFormatting.confidenceSourceExplanation("custom-source")
        #expect(expl.contains("custom-source"))
    }

    /// Mirrors CognitiveEngine email merge: extension `with` then struct quality `with` preserves execution trace.
    @Test func mergePattern_preservesQualityAndRetryFromChildRecord() {
        let parent = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive these",
            chosenProvider: "openai",
            chosenModel: "gpt-4",
            alternativesConsidered: ["ollama:llama"],
            selectionReasoning: "Picked for speed",
            confidence: 0.5,
            reasoningSummary: "Processing",
            confidenceSource: "heuristic",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded
        )
        let child = DecisionRecord(
            initiator: "email_command",
            sourceCommand: "archive these",
            chosenProvider: "ollama",
            chosenModel: "llama",
            confidence: 0.8,
            reasoningSummary: "Executed",
            confidenceSource: "model",
            fallbackUsed: true,
            fallbackPath: ["preferred:openai", "final:ollama:llama"],
            retryCount: 2,
            safetyOutcome: .bypassed,
            qualityGrade: "marginal",
            refinementScore: 0.72,
            qualityIssues: ["vague summary"],
            qualitySource: "quality-gate",
            executionOutcome: .partial
        )
        var merged = parent.with(
            chosenProvider: child.chosenProvider,
            chosenModel: child.chosenModel,
            fallbackUsed: child.fallbackUsed,
            fallbackPath: child.fallbackPath,
            retryCount: child.retryCount,
            actualTokensUsed: 100
        )
        merged = merged.with(
            qualityGrade: child.qualityGrade,
            refinementScore: child.refinementScore,
            qualityIssues: child.qualityIssues,
            qualitySource: child.qualitySource,
            verifierOutcome: child.verifierOutcome
        )
        #expect(merged.qualityGrade == "marginal")
        #expect(merged.qualitySource == "quality-gate")
        #expect(merged.refinementScore == 0.72)
        #expect(merged.qualityIssues == ["vague summary"])
        #expect(merged.retryCount == 2)
        #expect(merged.selectionReasoning == "Picked for speed")
        #expect(merged.alternativesConsidered == ["ollama:llama"])
    }
}
