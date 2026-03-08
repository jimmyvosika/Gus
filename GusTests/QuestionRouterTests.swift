import XCTest
@testable import Gus

final class QuestionRouterTests: XCTestCase {
    func testEscalationChainDefaults() {
        let chain = QuestionRouter.EscalationChain.default
        XCTAssertEqual(chain.steps.count, 4)
        XCTAssertEqual(chain.steps[0].channel, .appNotification)
        XCTAssertEqual(chain.steps[0].delayMinutes, 0)
        XCTAssertEqual(chain.steps[1].channel, .whatsApp)
        XCTAssertEqual(chain.steps[1].delayMinutes, 10)
    }

    func testShouldEscalateAfterDelay() {
        let router = QuestionRouter()
        let question = QuestionRouter.PendingQuestion(
            taskID: UUID(),
            messageID: UUID(),
            content: "Which DB?",
            askedAt: Date().addingTimeInterval(-660), // 11 minutes ago
            lastEscalationStep: 0
        )
        XCTAssertTrue(router.shouldEscalate(question))
    }

    func testShouldNotEscalateTooSoon() {
        let router = QuestionRouter()
        let question = QuestionRouter.PendingQuestion(
            taskID: UUID(),
            messageID: UUID(),
            content: "Which DB?",
            askedAt: Date().addingTimeInterval(-300), // 5 minutes ago
            lastEscalationStep: 0
        )
        XCTAssertFalse(router.shouldEscalate(question))
    }
}
