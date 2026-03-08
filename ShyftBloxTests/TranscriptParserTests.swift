import XCTest
@testable import ShyftBlox

final class TranscriptParserTests: XCTestCase {

    // MARK: - Format Detection

    func testDetectFormatPlainText() {
        XCTAssertEqual(TranscriptParser.detectFormat(filename: "meeting.txt"), .plainText)
        XCTAssertEqual(TranscriptParser.detectFormat(filename: "notes"), .plainText)
        XCTAssertEqual(TranscriptParser.detectFormat(filename: "meeting.md"), .plainText)
    }

    func testDetectFormatWebVTT() {
        XCTAssertEqual(TranscriptParser.detectFormat(filename: "meeting.vtt"), .webVTT)
        XCTAssertEqual(TranscriptParser.detectFormat(filename: "call.webvtt"), .webVTT)
    }

    func testDetectFormatSubRip() {
        XCTAssertEqual(TranscriptParser.detectFormat(filename: "recording.srt"), .subRip)
    }

    // MARK: - Plain Text Parsing

    func testParsePlainTextWithSpeakers() {
        let content = """
        Alice: We need to fix the login bug.
        Bob: I'll handle the database migration.
        Alice: Great, let's also update the docs.
        """

        let lines = TranscriptParser.parsePlainText(content)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].speaker, "Alice")
        XCTAssertEqual(lines[0].text, "We need to fix the login bug.")
        XCTAssertEqual(lines[1].speaker, "Bob")
        XCTAssertEqual(lines[1].text, "I'll handle the database migration.")
        XCTAssertEqual(lines[2].speaker, "Alice")
        XCTAssertEqual(lines[2].text, "Great, let's also update the docs.")
    }

    func testParsePlainTextWithoutSpeakers() {
        let content = """
        Meeting started at 10:00 AM.
        Discussed the roadmap for Q2.
        Action items were assigned.
        """

        let lines = TranscriptParser.parsePlainText(content)
        XCTAssertEqual(lines.count, 3)
        XCTAssertNil(lines[0].speaker)
        XCTAssertEqual(lines[0].text, "Meeting started at 10:00 AM.")
    }

    func testParsePlainTextSkipsEmptyLines() {
        let content = """
        Line one.

        Line two.


        Line three.
        """

        let lines = TranscriptParser.parsePlainText(content)
        XCTAssertEqual(lines.count, 3)
    }

    // MARK: - WebVTT Parsing

    func testParseWebVTTBasic() {
        let content = """
        WEBVTT

        00:00:01.000 --> 00:00:05.000
        Hello, welcome to the meeting.

        00:00:05.500 --> 00:00:10.000
        Let's discuss the agenda.
        """

        let lines = TranscriptParser.parseWebVTT(content)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "Hello, welcome to the meeting.")
        XCTAssertNotNil(lines[0].timestamp)
        XCTAssertEqual(lines[1].text, "Let's discuss the agenda.")
    }

    func testParseWebVTTWithVoiceTags() {
        let content = """
        WEBVTT

        00:00:01.000 --> 00:00:05.000
        <v Alice>We need to fix the login bug.</v>

        00:00:05.500 --> 00:00:10.000
        <v Bob>I'll handle it.
        """

        let lines = TranscriptParser.parseWebVTT(content)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].speaker, "Alice")
        XCTAssertEqual(lines[0].text, "We need to fix the login bug.")
        XCTAssertEqual(lines[1].speaker, "Bob")
        XCTAssertEqual(lines[1].text, "I'll handle it.")
    }

    func testParseWebVTTSkipsNotes() {
        let content = """
        WEBVTT

        NOTE This is a comment

        00:00:01.000 --> 00:00:05.000
        Actual content here.
        """

        let lines = TranscriptParser.parseWebVTT(content)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].text, "Actual content here.")
    }

    // MARK: - SubRip Parsing

    func testParseSubRipBasic() {
        let content = """
        1
        00:00:01,000 --> 00:00:05,000
        Hello, welcome to the meeting.

        2
        00:00:05,500 --> 00:00:10,000
        Let's discuss the agenda.
        """

        let lines = TranscriptParser.parseSubRip(content)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "Hello, welcome to the meeting.")
        XCTAssertNotNil(lines[0].timestamp)
        XCTAssertEqual(lines[1].text, "Let's discuss the agenda.")
    }

    func testParseSubRipMultilineText() {
        let content = """
        1
        00:00:01,000 --> 00:00:05,000
        First line of dialogue
        continues on second line.

        2
        00:00:06,000 --> 00:00:10,000
        Next cue.
        """

        let lines = TranscriptParser.parseSubRip(content)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].text.contains("First line"))
        XCTAssertTrue(lines[0].text.contains("continues"))
    }

    // MARK: - Normalize

    func testNormalizeWithSpeakers() {
        let lines = [
            TranscriptParser.ParsedLine(speaker: "Alice", text: "Hello", timestamp: nil),
            TranscriptParser.ParsedLine(speaker: "Bob", text: "Hi there", timestamp: nil),
            TranscriptParser.ParsedLine(speaker: nil, text: "Meeting adjourned.", timestamp: nil),
        ]

        let normalized = TranscriptParser.normalize(lines)
        XCTAssertEqual(normalized, "Alice: Hello\nBob: Hi there\nMeeting adjourned.")
    }

    // MARK: - Full Parse Pipeline

    func testFullParsePipeline() {
        let content = """
        Alice: We need to fix the login bug by Friday.
        Bob: I can do the backend part.
        Alice: Great. Also update the README.
        """

        let result = TranscriptParser.parse(content: content, format: .plainText)
        XCTAssertEqual(result.lines.count, 3)
        XCTAssertTrue(result.normalizedText.contains("Alice: We need to fix"))
        XCTAssertTrue(result.normalizedText.contains("Bob: I can do"))
    }
}
