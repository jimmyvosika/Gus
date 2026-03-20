import XCTest
@testable import Gus

final class ComposeAttachmentTests: XCTestCase {

    func testComposeAttachmentInit() {
        let url = URL(fileURLWithPath: "/tmp/test.pdf")
        let attachment = ComposeAttachment(
            id: UUID(), filename: "report.pdf", contentType: "application/pdf",
            fileURL: url, fileSize: 1024, isForwarded: false
        )
        XCTAssertEqual(attachment.filename, "report.pdf")
        XCTAssertEqual(attachment.contentType, "application/pdf")
        XCTAssertEqual(attachment.fileSize, 1024)
        XCTAssertFalse(attachment.isForwarded)
    }

    func testComposeAttachmentFileType() {
        let url = URL(fileURLWithPath: "/tmp/photo.png")
        let attachment = ComposeAttachment(
            id: UUID(), filename: "photo.png", contentType: "image/png",
            fileURL: url, fileSize: 2048, isForwarded: false
        )
        XCTAssertEqual(attachment.fileType, .image)
    }

    func testComposeAttachmentFormattedSize() {
        let url = URL(fileURLWithPath: "/tmp/file.zip")
        let small = ComposeAttachment(id: UUID(), filename: "f.zip", contentType: "application/zip", fileURL: url, fileSize: 512, isForwarded: false)
        XCTAssertEqual(small.formattedFileSize, "512 B")

        let medium = ComposeAttachment(id: UUID(), filename: "f.zip", contentType: "application/zip", fileURL: url, fileSize: 2048, isForwarded: false)
        XCTAssertEqual(medium.formattedFileSize, "2 KB")

        let large = ComposeAttachment(id: UUID(), filename: "f.zip", contentType: "application/zip", fileURL: url, fileSize: 5_242_880, isForwarded: false)
        XCTAssertEqual(large.formattedFileSize, "5.0 MB")
    }

    func testComposeInlineImageInit() {
        let url = URL(fileURLWithPath: "/tmp/paste-001.png")
        let img = ComposeInlineImage(
            id: UUID(), contentID: "cid-abc-123", filename: "paste-001.png",
            contentType: "image/png", fileURL: url
        )
        XCTAssertEqual(img.contentID, "cid-abc-123")
        XCTAssertEqual(img.filename, "paste-001.png")
        XCTAssertEqual(img.contentType, "image/png")
    }

    // MARK: - EmailComposeData

    func testEmailComposeDataDefaultsNoAttachments() {
        let data = EmailComposeData(
            toAddresses: ["test@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Hello", bodyText: "Body", bodyHTML: ""
        )
        XCTAssertTrue(data.attachments.isEmpty)
        XCTAssertTrue(data.inlineImages.isEmpty)
    }

    func testEmailComposeDataWithAttachments() {
        let url = URL(fileURLWithPath: "/tmp/test.pdf")
        let attachment = ComposeAttachment(
            id: UUID(), filename: "test.pdf", contentType: "application/pdf",
            fileURL: url, fileSize: 1024, isForwarded: false
        )
        var data = EmailComposeData(
            toAddresses: ["test@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Hello", bodyText: "Body", bodyHTML: ""
        )
        data.attachments = [attachment]
        XCTAssertEqual(data.attachments.count, 1)
    }

    func testEmailComposeDataTotalAttachmentSize() {
        let url = URL(fileURLWithPath: "/tmp/test.pdf")
        let a1 = ComposeAttachment(id: UUID(), filename: "a.pdf", contentType: "application/pdf", fileURL: url, fileSize: 1000, isForwarded: false)
        let a2 = ComposeAttachment(id: UUID(), filename: "b.pdf", contentType: "application/pdf", fileURL: url, fileSize: 2000, isForwarded: false)
        var data = EmailComposeData(
            toAddresses: ["test@test.com"], ccAddresses: [], bccAddresses: [],
            subject: "Hello", bodyText: "Body", bodyHTML: ""
        )
        data.attachments = [a1, a2]
        XCTAssertEqual(data.totalAttachmentSize, 3000)
    }
}
