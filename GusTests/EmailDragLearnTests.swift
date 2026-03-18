import Testing
@testable import Gus

@Suite("EmailDragLearnSheet")
struct EmailDragLearnTests {
    @Test("ruleSpec creates label rule with sender domain")
    func testRuleSpecFromSenderDomain() {
        let filter = GUSEmailFilter(
            name: "Newsletters", icon: "newspaper",
            colorHex: "#FF9632", filterType: "gusCategory",
            categoryRaw: "newsletters", sortOrder: 1
        )
        let spec = EmailDragLearnSheet.ruleSpec(
            senderAddress: "newsletter@techcrunch.com",
            filter: filter
        )
        #expect(spec.senderDomain == "techcrunch.com")
        #expect(spec.actionType == .label)
        #expect(spec.targetLabel == "Newsletters")
        #expect(spec.humanDescription.contains("techcrunch.com"))
    }

    @Test("senderDomain extracts domain from email address")
    func testSenderDomainExtraction() {
        #expect(EmailDragLearnSheet.senderDomain(from: "foo@bar.com") == "bar.com")
        #expect(EmailDragLearnSheet.senderDomain(from: "invalid") == "invalid")
    }
}
