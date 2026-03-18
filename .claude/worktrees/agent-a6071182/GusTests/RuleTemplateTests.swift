import XCTest
@testable import Gus

final class RuleTemplateTests: XCTestCase {

    func testTemplatesNotEmpty() {
        XCTAssertFalse(RuleTemplateProvider.templates.isEmpty)
    }

    func testEachTemplateHasRules() {
        for template in RuleTemplateProvider.templates {
            XCTAssertFalse(template.rules.isEmpty, "\(template.name) should have rules")
            XCTAssertFalse(template.name.isEmpty)
            XCTAssertFalse(template.description.isEmpty)
        }
    }

    func testSwiftTemplateContents() {
        let swift = RuleTemplateProvider.templates.first { $0.name == "Swift / Xcode" }
        XCTAssertNotNil(swift)
        XCTAssertTrue(swift!.rules.count >= 4)
        XCTAssertTrue(swift!.rules.contains { $0.name == "Allow xcodebuild/xcodegen" })
    }

    func testGeneralSafetyTemplateContents() {
        let safety = RuleTemplateProvider.templates.first { $0.name == "General Safety" }
        XCTAssertNotNil(safety)
        XCTAssertTrue(safety!.rules.contains { $0.name == "Deny sudo" })
        XCTAssertTrue(safety!.rules.contains { $0.name == "Deny force-push" })
    }

    func testAllRulesHaveValidPriority() {
        for template in RuleTemplateProvider.templates {
            for rule in template.rules {
                XCTAssertGreaterThanOrEqual(rule.priority, 0)
                XCTAssertLessThanOrEqual(rule.priority, 200)
            }
        }
    }
}
