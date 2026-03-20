import XCTest
@testable import Gus

final class GmailMIMEBuilderTests: XCTestCase {

    func testPlainTextOnly() {
        let data = EmailComposeData(
            toAddresses: ["to@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Hello", bodyText: "Plain body", bodyHTML: ""
        )
        let raw = GmailMIMEBuilder.buildRawMessage(data: data)
        XCTAssertFalse(raw.isEmpty)
        XCTAssertFalse(raw.contains("+"))
        XCTAssertFalse(raw.contains("/"))
        XCTAssertFalse(raw.contains("="))
    }

    func testWithHTMLBody() {
        let data = EmailComposeData(
            toAddresses: ["to@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Hello", bodyText: "Plain", bodyHTML: "<html><body>Rich</body></html>"
        )
        let raw = GmailMIMEBuilder.buildRawMessage(data: data)
        if let decoded = GmailMIMEBuilder.base64urlDecode(raw) {
            let str = String(data: decoded, encoding: .utf8) ?? ""
            XCTAssertTrue(str.contains("multipart/alternative"))
            XCTAssertTrue(str.contains("text/plain"))
            XCTAssertTrue(str.contains("text/html"))
        } else {
            XCTFail("Failed to decode base64url")
        }
    }

    func testWithAttachment() throws {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("test-att-\(UUID().uuidString).txt")
        try "file content".data(using: .utf8)!.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let attachment = ComposeAttachment(
            id: UUID(), filename: "test-attachment.txt", contentType: "text/plain",
            fileURL: fileURL, fileSize: 12, isForwarded: false
        )
        var data = EmailComposeData(
            toAddresses: ["to@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "With Att", bodyText: "Body", bodyHTML: ""
        )
        data.attachments = [attachment]

        let raw = GmailMIMEBuilder.buildRawMessage(data: data)
        if let decoded = GmailMIMEBuilder.base64urlDecode(raw) {
            let str = String(data: decoded, encoding: .utf8) ?? ""
            XCTAssertTrue(str.contains("multipart/mixed"))
            XCTAssertTrue(str.contains("Content-Disposition: attachment"))
            XCTAssertTrue(str.contains("test-attachment.txt"))
        } else {
            XCTFail("Failed to decode")
        }
    }

    func testWithInlineImage() throws {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("inline-\(UUID().uuidString).png")
        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x00, 0x02, 0x00, 0x01, 0xE2, 0x21, 0xBC, 0x33, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])
        try pngData.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let inlineImage = ComposeInlineImage(
            id: UUID(), contentID: "cid-123", filename: "inline-1.png",
            contentType: "image/png", fileURL: fileURL
        )
        var data = EmailComposeData(
            toAddresses: ["to@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Inline", bodyText: "Body",
            bodyHTML: "<html><body>Hello <img src=\"cid:cid-123\"></body></html>"
        )
        data.inlineImages = [inlineImage]

        let raw = GmailMIMEBuilder.buildRawMessage(data: data)
        if let decoded = GmailMIMEBuilder.base64urlDecode(raw) {
            let str = String(data: decoded, encoding: .utf8) ?? ""
            XCTAssertTrue(str.contains("multipart/related"))
            XCTAssertTrue(str.contains("Content-ID: <cid-123>"))
            XCTAssertTrue(str.contains("Content-Disposition: inline"))
        } else {
            XCTFail("Failed to decode")
        }
    }

    func testBase64urlRoundTrip() {
        let original = "Hello, World! This is a test."
        let encoded = Data(original.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let decoded = GmailMIMEBuilder.base64urlDecode(encoded)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(String(data: decoded!, encoding: .utf8), original)
    }

    func testWithReplyHeaders() {
        let data = EmailComposeData(
            toAddresses: ["to@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Re: Thread", bodyText: "Reply body", bodyHTML: ""
        )
        let raw = GmailMIMEBuilder.buildRawMessage(data: data, inReplyTo: "<msg-123@mail.com>", references: "<msg-122@mail.com> <msg-123@mail.com>")
        if let decoded = GmailMIMEBuilder.base64urlDecode(raw) {
            let str = String(data: decoded, encoding: .utf8) ?? ""
            XCTAssertTrue(str.contains("In-Reply-To: <msg-123@mail.com>"))
            XCTAssertTrue(str.contains("References:"))
        } else {
            XCTFail("Failed to decode")
        }
    }
}
