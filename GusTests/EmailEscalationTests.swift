import XCTest
import SwiftData
@testable import Gus

final class EmailEscalationTests: XCTestCase {

    // MARK: - QuestionRouter Email Channel

    func testQuestionRouterHasEmailChannel() {
        let channel = QuestionRouter.Channel.email
        XCTAssertEqual(channel.rawValue, "email")
    }

    func testDefaultEscalationChainIncludesEmail() {
        let chain = QuestionRouter.EscalationChain.default
        let emailStep = chain.steps.first(where: { $0.channel == .email })
        XCTAssertNotNil(emailStep)
        XCTAssertEqual(emailStep?.delayMinutes, 30)
    }

    func testQuestionRouterEmailServiceProperty() {
        let router = QuestionRouter()
        XCTAssertNil(router.emailEscalationService)
    }

    // MARK: - Email Escalation Service Availability

    func testEscalationNotAvailableWithoutRecipient() throws {
        let schema = Schema([
            EmailAccount.self, EmailMessage.self,
            EmailFilterRule.self, EmailContact.self,
            EmailDraft.self, EmailWritingStyle.self, EmailMetrics.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let oauthService = OAuthService()
        let syncService = EmailSyncService(modelContext: context, oauthService: oauthService)
        let service = EmailEscalationService(modelContext: context, syncService: syncService)

        // No recipient configured, no accounts
        XCTAssertFalse(service.isAvailable)
    }

    // MARK: - API Route Existence

    func testEmailAPIRoutes() throws {
        let schema = Schema([
            Project.self, ProjectRules.self, Week.self,
            WeeklyOverride.self, Session.self, PlanQueueItem.self,
            ProjectTask.self,
            PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self,
            WorkbenchSession.self,
            MeetingTranscript.self, WorkItem.self,
            OvernightBatch.self,
            TonightQueueEntry.self,
            TokenUsageRecord.self,
            AgentStep.self,
            TaskMessage.self,
            SecretEntry.self,
            EmailAccount.self, EmailMessage.self,
            EmailFilterRule.self, EmailContact.self,
            EmailDraft.self, EmailWritingStyle.self, EmailMetrics.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let router = APIRouter(modelContext: context)

        // GET /v1/email/accounts should return 200 with empty array
        let accountsResponse = router.route(method: "GET", path: "/v1/email/accounts", body: nil)
        XCTAssertTrue(accountsResponse.contains("200"))
        XCTAssertTrue(accountsResponse.contains("[]"))

        // GET /v1/email/messages should return 200
        let messagesResponse = router.route(method: "GET", path: "/v1/email/messages", body: nil)
        XCTAssertTrue(messagesResponse.contains("200"))

        // GET /v1/email/unread should return count
        let unreadResponse = router.route(method: "GET", path: "/v1/email/unread", body: nil)
        XCTAssertTrue(unreadResponse.contains("unreadCount"))
        XCTAssertTrue(unreadResponse.contains("0"))

        // POST /v1/email/send without body should return 400
        let sendResponse = router.route(method: "POST", path: "/v1/email/send", body: nil)
        XCTAssertTrue(sendResponse.contains("400"))
    }
}
