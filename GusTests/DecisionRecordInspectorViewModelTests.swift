import Foundation
import Testing
@testable import Gus

/// Post-action trace UX: pin the focused decision to the top of the inspector list.
@MainActor
struct DecisionRecordInspectorViewModelTests {

    private func makeRecord(id: UUID = UUID()) -> DecisionRecord {
        DecisionRecord(
            id: id,
            initiator: "test",
            sourceCommand: "test",
            chosenProvider: LLMProvider.ollama.rawValue,
            chosenModel: "test-model",
            confidence: 0.5,
            reasoningSummary: "test",
            safetyOutcome: .bypassed,
            executionOutcome: .succeeded
        )
    }

    @Test func recordsByPinningFocus_movesMatchToFront() {
        let a = UUID(), b = UUID(), c = UUID()
        let input = [makeRecord(id: a), makeRecord(id: b), makeRecord(id: c)]
        let out = DecisionRecordInspectorViewModel.recordsByPinningFocus(input, focus: b)
        #expect(out.first?.id == b)
        #expect(out.map(\.id) == [b, a, c])
    }

    @Test func recordsByPinningFocus_nilFocusPreservesOrder() {
        let a = UUID(), b = UUID()
        let input = [makeRecord(id: a), makeRecord(id: b)]
        let out = DecisionRecordInspectorViewModel.recordsByPinningFocus(input, focus: nil)
        #expect(out.map(\.id) == [a, b])
    }

    @Test func recordsByPinningFocus_missingIdPreservesOrder() {
        let a = UUID(), b = UUID()
        let input = [makeRecord(id: a), makeRecord(id: b)]
        let missing = UUID()
        let out = DecisionRecordInspectorViewModel.recordsByPinningFocus(input, focus: missing)
        #expect(out.map(\.id) == [a, b])
    }
}
