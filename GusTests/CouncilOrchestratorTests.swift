import XCTest
@testable import Gus

final class CouncilOrchestratorTests: XCTestCase {
    var tempDir: URL!
    var registry: PersonalityRegistry!

    override func setUp() {
        tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        registry = PersonalityRegistry(storageDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testAssembleAlwaysIncludesSkepticalReviewer() {
        let ids = CouncilOrchestrator.assembleTeam(
            taskDescription: "Build a REST API for user management",
            candidateIDs: ["systems-architect", "software-engineer", "ux-designer", "data-analyst", "growth-hacker"],
            registry: registry
        )
        XCTAssertTrue(ids.contains("skeptical-reviewer"))
        XCTAssertLessThanOrEqual(ids.count, 5)
        XCTAssertGreaterThanOrEqual(ids.count, 3)
    }

    func testAssembleRespectsMinMax() {
        let ids = CouncilOrchestrator.assembleTeam(
            taskDescription: "Write a poem",
            candidateIDs: ["storyteller"],
            registry: registry
        )
        XCTAssertGreaterThanOrEqual(ids.count, 3) // padded to minimum
        XCTAssertTrue(ids.contains("skeptical-reviewer"))
    }

    func testAssemblePadsToMinimum() {
        let ids = CouncilOrchestrator.assembleTeam(
            taskDescription: "Simple task",
            candidateIDs: [],
            registry: registry
        )
        XCTAssertGreaterThanOrEqual(ids.count, 3)
        XCTAssertTrue(ids.contains("skeptical-reviewer"))
    }

    func testAssembleCapsAtMax() {
        let allIDs = registry.allPersonalities.map(\.id)
        let ids = CouncilOrchestrator.assembleTeam(
            taskDescription: "Complex multi-domain task",
            candidateIDs: allIDs,
            registry: registry,
            maxAgents: 5
        )
        XCTAssertLessThanOrEqual(ids.count, 5)
        XCTAssertTrue(ids.contains("skeptical-reviewer"))
    }

    func testAssembleDoesNotDuplicateSkepticalReviewer() {
        let ids = CouncilOrchestrator.assembleTeam(
            taskDescription: "Review code quality",
            candidateIDs: ["skeptical-reviewer", "software-engineer", "systems-architect"],
            registry: registry
        )
        let skepticalCount = ids.filter { $0 == "skeptical-reviewer" }.count
        XCTAssertEqual(skepticalCount, 1)
        XCTAssertGreaterThanOrEqual(ids.count, 3)
    }

    func testAssembleCustomMinMax() {
        let ids = CouncilOrchestrator.assembleTeam(
            taskDescription: "Tiny task",
            candidateIDs: ["storyteller"],
            registry: registry,
            minAgents: 2,
            maxAgents: 4
        )
        XCTAssertGreaterThanOrEqual(ids.count, 2)
        XCTAssertLessThanOrEqual(ids.count, 4)
        XCTAssertTrue(ids.contains("skeptical-reviewer"))
    }
}
