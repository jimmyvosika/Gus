import XCTest
@testable import Gus

final class DraftAttachmentMetadataTests: XCTestCase {

    func testMetadataRoundTrip() throws {
        let metadata = [
            DraftAttachmentMetadata(
                filename: "report.pdf", contentType: "application/pdf",
                fileSize: 1024, storageFilename: "abc-123.pdf",
                isInline: false, contentID: nil
            ),
            DraftAttachmentMetadata(
                filename: "photo.png", contentType: "image/png",
                fileSize: 2048, storageFilename: "def-456.png",
                isInline: true, contentID: "cid-789"
            ),
        ]

        let encoded = try JSONEncoder().encode(metadata)
        let decoded = try JSONDecoder().decode([DraftAttachmentMetadata].self, from: encoded)

        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].filename, "report.pdf")
        XCTAssertFalse(decoded[0].isInline)
        XCTAssertNil(decoded[0].contentID)
        XCTAssertTrue(decoded[1].isInline)
        XCTAssertEqual(decoded[1].contentID, "cid-789")
        XCTAssertEqual(decoded[1].storageFilename, "def-456.png")
    }

    func testMetadataEmpty() throws {
        let metadata: [DraftAttachmentMetadata] = []
        let encoded = try JSONEncoder().encode(metadata)
        let decoded = try JSONDecoder().decode([DraftAttachmentMetadata].self, from: encoded)
        XCTAssertTrue(decoded.isEmpty)
    }
}
