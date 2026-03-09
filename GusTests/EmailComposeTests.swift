import XCTest
import SwiftData
@testable import Gus

final class EmailComposeTests: XCTestCase {

    // MARK: - Draft Model

    func testDraftInitDefaults() {
        let accountID = UUID()
        let draft = EmailDraft(accountID: accountID)
        XCTAssertEqual(draft.accountID, accountID)
        XCTAssertTrue(draft.isDraft)
        XCTAssertFalse(draft.isSent)
        XCTAssertTrue(draft.toAddresses.isEmpty)
        XCTAssertTrue(draft.subject.isEmpty)
    }

    func testDraftAddressEncoding() {
        let draft = EmailDraft(accountID: UUID())
        draft.toAddresses = ["a@b.com", "c@d.com"]
        XCTAssertEqual(draft.toAddresses.count, 2)
        XCTAssertEqual(draft.toAddresses[0], "a@b.com")

        draft.ccAddresses = ["cc@test.com"]
        XCTAssertEqual(draft.ccAddresses.count, 1)

        draft.bccAddresses = ["bcc@test.com"]
        XCTAssertEqual(draft.bccAddresses.count, 1)
    }

    // MARK: - Reply Draft

    func testReplyDraftFromMessage() {
        let message = EmailMessage(providerMessageID: "msg-1", accountID: UUID())
        message.fromAddress = "sender@example.com"
        message.subject = "Original Subject"
        message.threadID = "thread-1"

        let accountID = UUID()
        let draft = EmailComposeService.replyDraft(from: message, accountID: accountID)

        XCTAssertEqual(draft.accountID, accountID)
        XCTAssertEqual(draft.toAddresses, ["sender@example.com"])
        XCTAssertEqual(draft.subject, "Re: Original Subject")
        XCTAssertEqual(draft.inReplyToMessageID, "msg-1")
        XCTAssertEqual(draft.threadID, "thread-1")
    }

    func testReplyDraftDoesNotDoublePrefix() {
        let message = EmailMessage(providerMessageID: "msg-1", accountID: UUID())
        message.fromAddress = "sender@example.com"
        message.subject = "Re: Already Replied"

        let draft = EmailComposeService.replyDraft(from: message, accountID: UUID())
        XCTAssertEqual(draft.subject, "Re: Already Replied") // No double Re:
    }

    // MARK: - Suggestion Prompt

    func testSuggestionPromptConstruction() {
        let input = EmailSuggestionService.EmailSuggestionInput(
            fromAddress: "boss@work.com",
            subject: "Meeting Tomorrow",
            bodySnippet: "Can we meet at 3pm?"
        )

        let prompt = EmailSuggestionService.buildSuggestionPrompt(
            originalEmail: input,
            styleProfile: nil
        )

        XCTAssertTrue(prompt.contains("boss@work.com"))
        XCTAssertTrue(prompt.contains("Meeting Tomorrow"))
        XCTAssertTrue(prompt.contains("3 reply"))
        XCTAssertTrue(prompt.contains("JSON array"))
    }

    func testSuggestionPromptWithStyle() {
        let input = EmailSuggestionService.EmailSuggestionInput(
            fromAddress: "test@test.com",
            subject: "Hello",
            bodySnippet: "Hi there"
        )

        var style = EmailWritingStyle.StyleProfile()
        style.commonGreetings = ["Hi", "Hey"]
        style.preferredTone = "casual"

        let prompt = EmailSuggestionService.buildSuggestionPrompt(
            originalEmail: input,
            styleProfile: style
        )

        XCTAssertTrue(prompt.contains("Hi, Hey"))
        XCTAssertTrue(prompt.contains("casual"))
    }

    // MARK: - Suggestion Parsing

    func testParseSuggestions() {
        let json = """
        [
            {"label": "Brief", "body": "Sounds good, see you then."},
            {"label": "Detailed", "body": "Thank you for the invitation. I'll be there at 3pm."},
            {"label": "Decline", "body": "I'm unable to make it tomorrow, can we reschedule?"}
        ]
        """
        let suggestions = EmailSuggestionService.parseSuggestions(json)
        XCTAssertEqual(suggestions.count, 3)
        XCTAssertEqual(suggestions[0].label, "Brief")
        XCTAssertEqual(suggestions[2].label, "Decline")
    }

    func testParseSuggestionsWithFences() {
        let json = """
        ```json
        [{"label": "Quick", "body": "OK!"}]
        ```
        """
        let suggestions = EmailSuggestionService.parseSuggestions(json)
        XCTAssertEqual(suggestions.count, 1)
    }

    func testParseSuggestionsInvalidJSON() {
        let suggestions = EmailSuggestionService.parseSuggestions("not json")
        XCTAssertTrue(suggestions.isEmpty)
    }

    // MARK: - Style Learning

    func testStyleLearningPromptConstruction() {
        let emails = [
            EmailSuggestionService.StyleLearningEmail(
                toAddress: "friend@test.com",
                subject: "Lunch?",
                bodySnippet: "Hey! Want to grab lunch?"
            ),
            EmailSuggestionService.StyleLearningEmail(
                toAddress: "boss@work.com",
                subject: "Report",
                bodySnippet: "Dear Sir, Please find attached..."
            ),
        ]

        let prompt = EmailSuggestionService.buildStyleLearningPrompt(sentEmails: emails)
        XCTAssertTrue(prompt.contains("[1]"))
        XCTAssertTrue(prompt.contains("[2]"))
        XCTAssertTrue(prompt.contains("friend@test.com"))
        XCTAssertTrue(prompt.contains("commonGreetings"))
    }

    func testParseStyleProfile() {
        let json = """
        {
            "commonGreetings": ["Hi", "Hey"],
            "commonSignOffs": ["Best", "Thanks"],
            "averageSentenceLength": 12,
            "preferredTone": "casual",
            "usesEmojis": true,
            "formalityLevel": "casual"
        }
        """
        let profile = EmailSuggestionService.parseStyleProfile(json)
        XCTAssertNotNil(profile)
        XCTAssertEqual(profile?.commonGreetings, ["Hi", "Hey"])
        XCTAssertEqual(profile?.preferredTone, "casual")
        XCTAssertEqual(profile?.usesEmojis, true)
    }

    func testParseStyleProfileInvalid() {
        let profile = EmailSuggestionService.parseStyleProfile("invalid")
        XCTAssertNil(profile)
    }

    // MARK: - Writing Style Model

    func testWritingStyleDefaults() {
        let accountID = UUID()
        let style = EmailWritingStyle(accountID: accountID)
        XCTAssertEqual(style.accountID, accountID)
        XCTAssertEqual(style.sampleCount, 0)
        XCTAssertEqual(style.styleProfile.preferredTone, "neutral")
        XCTAssertTrue(style.styleProfile.commonGreetings.isEmpty)
    }

    func testWritingStyleProfileRoundTrip() {
        let style = EmailWritingStyle(accountID: UUID())
        var profile = EmailWritingStyle.StyleProfile()
        profile.commonGreetings = ["Hello"]
        profile.preferredTone = "formal"
        style.styleProfile = profile

        XCTAssertEqual(style.styleProfile.commonGreetings, ["Hello"])
        XCTAssertEqual(style.styleProfile.preferredTone, "formal")
    }
}
