import XCTest
@testable import Gus

final class GusTests: XCTestCase {
    func testPlaceholder() {
        XCTAssertTrue(true, "Project compiles and tests run")
    }

    /// Validates `GusLaunchContext` against the real test-host environment (see `docs/TESTING.md`).
    func testUnitTestHostDetectionMatchesXcodeHarness() {
        XCTAssertTrue(
            GusLaunchContext.isUnitTestHostProcess,
            "Expected XCTestSessionIdentifier, XCTestBundlePath, or XCTestConfigurationFilePath when Gus.app runs as TEST_HOST"
        )
    }
}
