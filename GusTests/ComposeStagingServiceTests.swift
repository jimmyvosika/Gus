import XCTest
@testable import Gus

final class ComposeStagingServiceTests: XCTestCase {

    func testStagingServiceCreatesDirectory() throws {
        let service = ComposeStagingService()
        let sessionID = UUID()
        let stagingDir = service.stagingDirectory(for: sessionID)
        XCTAssertTrue(stagingDir.path.contains(".gus/compose-staging/\(sessionID.uuidString)"))
    }

    func testStageFileFromURL() throws {
        let service = ComposeStagingService()
        let sessionID = UUID()
        let tempDir = FileManager.default.temporaryDirectory
        let sourceURL = tempDir.appendingPathComponent("test-source-\(UUID().uuidString).txt")
        try "Hello World".data(using: .utf8)!.write(to: sourceURL)

        let staged = try service.stageFile(sourceURL: sourceURL, filename: "test-source.txt", sessionID: sessionID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        let content = try String(contentsOf: staged, encoding: .utf8)
        XCTAssertEqual(content, "Hello World")

        service.cleanup(sessionID: sessionID)
        try? FileManager.default.removeItem(at: sourceURL)
    }

    func testStageFileFromData() throws {
        let service = ComposeStagingService()
        let sessionID = UUID()
        let data = "Test Data".data(using: .utf8)!
        let staged = try service.stageFile(data: data, filename: "pasted-image.png", sessionID: sessionID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        let readBack = try Data(contentsOf: staged)
        XCTAssertEqual(readBack, data)
        service.cleanup(sessionID: sessionID)
    }

    func testCleanupRemovesDirectory() throws {
        let service = ComposeStagingService()
        let sessionID = UUID()
        let data = "Test".data(using: .utf8)!
        _ = try service.stageFile(data: data, filename: "f.txt", sessionID: sessionID)
        let dir = service.stagingDirectory(for: sessionID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        service.cleanup(sessionID: sessionID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
}
