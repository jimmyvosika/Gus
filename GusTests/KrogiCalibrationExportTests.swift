import XCTest
@testable import Gus

final class KrogiCalibrationExportTests: XCTestCase {

    func testValidateExportPayloads() {
        XCTAssertTrue(KrogiCalibrationExportBuilder.validateExportPayloads())
    }

    func testWriteBundleCreatesExpectedFiles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "krogi-export-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try KrogiCalibrationExportBuilder.writeBundle(to: dir)

        let names = Set(try FileManager.default.contentsOfDirectory(atPath: dir.path))
        XCTAssertEqual(
            names,
            [
                "manifest.json",
                "role-calibration-prompts.json",
                "agent-roles.json",
                "personalities.json",
                "personality-calibration-prompts.json",
                "role-judge-contract.json",
                "KROGI_IMPORT.md"
            ]
        )

        let manifestData = try Data(contentsOf: dir.appending(path: "manifest.json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(KrogiCalibrationManifest.self, from: manifestData)
        XCTAssertEqual(manifest.gusExportVersion, KrogiCalibrationExportBuilder.gusExportVersion)
    }

    /// Manual: `touch /tmp/gus-krogi-export-requested` then run this test only (see `scripts/krogi-export-to-repo.sh`).
    func testExportKrogiBundleToExportsDirectory() throws {
        let trigger = URL(fileURLWithPath: "/tmp/gus-krogi-export-requested")
        guard FileManager.default.fileExists(atPath: trigger.path) else {
            throw XCTSkip("touch /tmp/gus-krogi-export-requested then run this test (see scripts/krogi-export-to-repo.sh)")
        }
        try? FileManager.default.removeItem(at: trigger)

        let repoRoot: URL
        if let src = ProcessInfo.processInfo.environment["SRCROOT"], !src.isEmpty {
            repoRoot = URL(fileURLWithPath: src, isDirectory: true)
        } else {
            repoRoot = URL(fileURLWithPath: #filePath, isDirectory: false)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
        }
        let out = repoRoot.appending(path: "exports/krogi-calibration-bundle/generated", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try KrogiCalibrationExportBuilder.writeBundle(to: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appending(path: "manifest.json").path))
    }
}
