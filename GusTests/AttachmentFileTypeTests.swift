import XCTest
@testable import Gus

final class AttachmentFileTypeTests: XCTestCase {
    func testImageExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "photo.jpg"), .image)
        XCTAssertEqual(AttachmentFileType.from(filename: "PHOTO.PNG"), .image)
        XCTAssertEqual(AttachmentFileType.from(filename: "file.heic"), .image)
    }

    func testPDFExtension() {
        XCTAssertEqual(AttachmentFileType.from(filename: "report.pdf"), .pdf)
    }

    func testSpreadsheetExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "data.xlsx"), .spreadsheet)
        XCTAssertEqual(AttachmentFileType.from(filename: "export.csv"), .spreadsheet)
    }

    func testDocumentExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "memo.docx"), .document)
        XCTAssertEqual(AttachmentFileType.from(filename: "notes.txt"), .document)
    }

    func testCodeExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "app.swift"), .code)
        XCTAssertEqual(AttachmentFileType.from(filename: "index.html"), .code)
    }

    func testArchiveExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "backup.zip"), .archive)
    }

    func testMediaExtensions() {
        XCTAssertEqual(AttachmentFileType.from(filename: "video.mp4"), .media)
        XCTAssertEqual(AttachmentFileType.from(filename: "song.mp3"), .media)
    }

    func testGenericFallback() {
        XCTAssertEqual(AttachmentFileType.from(filename: "unknown.xyz"), .generic)
        XCTAssertEqual(AttachmentFileType.from(filename: "noextension"), .generic)
    }

    func testMIMEFallback() {
        XCTAssertEqual(AttachmentFileType.from(filename: "file", contentType: "image/jpeg"), .image)
        XCTAssertEqual(AttachmentFileType.from(filename: "file", contentType: "application/pdf"), .pdf)
    }

    func testSFSymbolName() {
        XCTAssertEqual(AttachmentFileType.image.sfSymbol, "photo")
        XCTAssertEqual(AttachmentFileType.pdf.sfSymbol, "doc.richtext")
        XCTAssertEqual(AttachmentFileType.spreadsheet.sfSymbol, "tablecells")
        XCTAssertEqual(AttachmentFileType.generic.sfSymbol, "paperclip")
    }
}
