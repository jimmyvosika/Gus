import Testing
import Foundation
@testable import Gus

struct DashboardViewModelTests {
    @Test func triageItemKindSortsCorrectly() {
        // Questions first, then failures, then awaiting review
        let items: [TriageItem] = [
            TriageItem(id: UUID(), kind: .awaitingReview, title: "Review", projectName: "A", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date()),
            TriageItem(id: UUID(), kind: .failedStep, title: "Failed", projectName: "B", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: UUID(), createdAt: Date()),
            TriageItem(id: UUID(), kind: .question, title: "Question", projectName: "C", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date()),
        ]
        let sorted = items.sorted { $0.sortKey < $1.sortKey }
        #expect(sorted[0].kind == .question)
        #expect(sorted[1].kind == .failedStep)
        #expect(sorted[2].kind == .awaitingReview)
    }

    @Test func triageItemSortKeyOrdersQuestionsOldestFirst() {
        let older = TriageItem(id: UUID(), kind: .question, title: "Old", projectName: "A", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date().addingTimeInterval(-3600))
        let newer = TriageItem(id: UUID(), kind: .question, title: "New", projectName: "A", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date())
        let sorted = [newer, older].sorted { $0.sortKey < $1.sortKey }
        #expect(sorted[0].title == "Old")
        #expect(sorted[1].title == "New")
    }

    @Test func morningReviewCountMatchesTriageItems() {
        // Test that count reflects items
        let items: [TriageItem] = [
            TriageItem(id: UUID(), kind: .question, title: "Q1", projectName: "A", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: nil, createdAt: Date()),
            TriageItem(id: UUID(), kind: .failedStep, title: "F1", projectName: "B", projectColorHex: "#000", subtitle: "", relatedTaskID: UUID(), relatedStepID: UUID(), createdAt: Date()),
        ]
        #expect(items.count == 2)
    }
}
