import XCTest
@testable import Gus

final class PersonalityRegistryTests: XCTestCase {
    var registry: PersonalityRegistry!
    var tempDir: URL!

    override func setUp() {
        tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        registry = PersonalityRegistry(storageDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testLoadBuiltInPersonalities() {
        XCTAssertGreaterThanOrEqual(registry.allPersonalities.count, 25)
    }

    func testFindByID() {
        let arch = registry.personality(id: "systems-architect")
        XCTAssertNotNil(arch)
        XCTAssertEqual(arch?.category, .engineering)
    }

    func testFindByCategory() {
        let engineering = registry.personalities(in: .engineering)
        XCTAssertEqual(engineering.count, 5)
    }

    func testDevilsAdvocateAlwaysExists() {
        let da = registry.personality(id: "skeptical-reviewer")
        XCTAssertNotNil(da)
        XCTAssertEqual(da?.category, .qualityControl)
    }

    func testAddDiscoveredPersonality() {
        let custom = AgentPersonality.builtIn(
            id: "sports-nutrition",
            name: "Sports Nutrition Advisor",
            category: .research,
            mission: "Optimize athletic nutrition",
            thinkingStyle: "Evidence-based dietary analysis",
            priorities: ["performance", "recovery", "safety"]
        )
        var mutable = custom
        mutable.isBuiltIn = false
        registry.addDiscovered(mutable)
        XCTAssertNotNil(registry.personality(id: "sports-nutrition"))
        XCTAssertEqual(registry.discoveredPersonalities.count, 1)
    }

    func testMaxDiscoveredLimit() {
        for i in 0..<12 {
            var p = AgentPersonality.builtIn(
                id: "custom-\(i)", name: "Custom \(i)", category: .research,
                mission: "Test", thinkingStyle: "Test", priorities: ["test"]
            )
            p.isBuiltIn = false
            registry.addDiscovered(p)
        }
        XCTAssertLessThanOrEqual(registry.discoveredPersonalities.count, 10)
    }

    func testRetirePersonality() {
        var p = AgentPersonality.builtIn(
            id: "weak-one", name: "Weak", category: .research,
            mission: "Test", thinkingStyle: "Test", priorities: ["test"]
        )
        p.isBuiltIn = false
        registry.addDiscovered(p)
        registry.retire(id: "weak-one")
        XCTAssertNil(registry.personality(id: "weak-one"))
    }

    func testUpdateConfidence() {
        registry.updateConfidence(id: "systems-architect", delta: 0.1)
        let arch = registry.personality(id: "systems-architect")
        XCTAssertEqual(arch?.confidence ?? 0, 0.6, accuracy: 0.01)
    }

    func testSystemPromptGeneration() {
        let arch = registry.personality(id: "systems-architect")!
        let prompt = arch.systemPrompt
        XCTAssertTrue(prompt.contains("ROLE:"))
        XCTAssertTrue(prompt.contains("MISSION:"))
        XCTAssertTrue(prompt.contains("PRIORITIES:"))
    }

    func testPersistenceRoundTrip() {
        var p = AgentPersonality.builtIn(
            id: "persisted-one", name: "Persisted", category: .ideation,
            mission: "Test", thinkingStyle: "Test", priorities: ["test"]
        )
        p.isBuiltIn = false
        registry.addDiscovered(p)

        let registry2 = PersonalityRegistry(storageDirectory: tempDir)
        XCTAssertNotNil(registry2.personality(id: "persisted-one"))
    }

    func testRecordUsage() {
        registry.recordUsage(id: "systems-architect", success: true)
        let arch = registry.personality(id: "systems-architect")
        XCTAssertEqual(arch?.usageCount, 1)
        XCTAssertEqual(arch?.successRate ?? 0, 1.0, accuracy: 0.01)

        registry.recordUsage(id: "systems-architect", success: false)
        let arch2 = registry.personality(id: "systems-architect")
        XCTAssertEqual(arch2?.usageCount, 2)
        XCTAssertEqual(arch2?.successRate ?? 0, 0.5, accuracy: 0.01)
    }

    func testCannotRetireBuiltIn() {
        registry.retire(id: "systems-architect")
        XCTAssertNotNil(registry.personality(id: "systems-architect"))
    }

    func testAllCategoriesHaveFivePersonalities() {
        for category in PersonalityCategory.allCases {
            let count = registry.personalities(in: category).count
            XCTAssertEqual(count, 5, "Category \(category.label) should have 5 personalities, got \(count)")
        }
    }

    func testConfidenceClampedToRange() {
        registry.updateConfidence(id: "systems-architect", delta: 10.0)
        let arch = registry.personality(id: "systems-architect")
        XCTAssertEqual(arch?.confidence ?? 0, 1.0, accuracy: 0.01)

        registry.updateConfidence(id: "systems-architect", delta: -10.0)
        let arch2 = registry.personality(id: "systems-architect")
        XCTAssertEqual(arch2?.confidence ?? 0, 0.0, accuracy: 0.01)
    }
}
