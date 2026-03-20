import XCTest
@testable import Gus

final class OutlookAttachmentUploaderTests: XCTestCase {

    func testChunkRangesCalculation() {
        let ranges = OutlookAttachmentUploader.chunkRanges(fileSize: 10_000_000, chunkSize: 4_194_304)
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges[0].lowerBound, 0)
        XCTAssertEqual(ranges[0].upperBound, 4_194_303)
        XCTAssertEqual(ranges[1].lowerBound, 4_194_304)
        XCTAssertEqual(ranges[2].upperBound, 9_999_999)
    }

    func testChunkRangesExactMultiple() {
        let ranges = OutlookAttachmentUploader.chunkRanges(fileSize: 8_388_608, chunkSize: 4_194_304)
        XCTAssertEqual(ranges.count, 2)
        XCTAssertEqual(ranges[0].upperBound, 4_194_303)
        XCTAssertEqual(ranges[1].upperBound, 8_388_607)
    }

    func testChunkRangesSingleChunk() {
        let ranges = OutlookAttachmentUploader.chunkRanges(fileSize: 1_000_000, chunkSize: 4_194_304)
        XCTAssertEqual(ranges.count, 1)
        XCTAssertEqual(ranges[0], 0...999_999)
    }

    func testContentRangeHeader() {
        let header = OutlookAttachmentUploader.contentRangeHeader(range: 0...4_194_303, totalSize: 10_000_000)
        XCTAssertEqual(header, "bytes 0-4194303/10000000")
    }

    func testContentRangeHeaderLastChunk() {
        let header = OutlookAttachmentUploader.contentRangeHeader(range: 8_388_608...9_999_999, totalSize: 10_000_000)
        XCTAssertEqual(header, "bytes 8388608-9999999/10000000")
    }
}
