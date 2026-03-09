import Testing
import Foundation
@testable import Gus

struct QuestionRouterHoldTests {
    @Test func escalationsHeldWhenNotificationsNotAllowed() {
        let router = QuestionRouter()
        router.notificationsAllowed = false
        router.ask(taskID: UUID(), messageID: UUID(), content: "Test question")

        // Should have 1 held escalation (the app notification was suppressed)
        #expect(router.heldEscalationCount == 1)
    }

    @Test func escalationsFlushWhenNotificationsBecomesAllowed() {
        let router = QuestionRouter()
        router.notificationsAllowed = false
        router.ask(taskID: UUID(), messageID: UUID(), content: "Test question")
        #expect(router.heldEscalationCount == 1)

        // Notifications become allowed (meeting ended)
        router.notificationsAllowed = true
        router.flushHeldEscalations()
        #expect(router.heldEscalationCount == 0)
    }

    @Test func escalationsNotHeldWhenNotificationsAllowed() {
        let router = QuestionRouter()
        router.notificationsAllowed = true
        router.ask(taskID: UUID(), messageID: UUID(), content: "Test question")
        #expect(router.heldEscalationCount == 0)
    }

    @Test func longWaitingQuestionsEscalateImmediatelyOnFlush() {
        let router = QuestionRouter()
        router.notificationsAllowed = false

        // Create a question that's been waiting 31 minutes
        let messageID = UUID()
        let question = QuestionRouter.PendingQuestion(
            taskID: UUID(),
            messageID: messageID,
            content: "Urgent question",
            askedAt: Date().addingTimeInterval(-1860), // 31 min ago
            lastEscalationStep: -1
        )
        router.holdEscalation(question: question)
        #expect(router.heldEscalationCount == 1)

        // On flush, this should be flagged as urgent (>30 min)
        let urgent = router.urgentHeldEscalations(thresholdMinutes: 30)
        #expect(urgent.count == 1)
    }
}
