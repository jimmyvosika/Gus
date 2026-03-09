import Testing
@testable import Gus

struct IdleDetectionTests {
    @Test func idleLevelRawValueRoundTrips() {
        for level in IdleLevel.allCases {
            #expect(IdleLevel(rawValue: level.rawValue) == level)
        }
    }

    @Test func idleLevelHasLabels() {
        #expect(IdleLevel.active.label == "Active")
        #expect(IdleLevel.idle.label == "Idle")
        #expect(IdleLevel.deepIdle.label == "Deep Idle")
    }

    @Test func idleLevelHasIcons() {
        #expect(!IdleLevel.active.icon.isEmpty)
        #expect(!IdleLevel.idle.icon.isEmpty)
        #expect(!IdleLevel.deepIdle.icon.isEmpty)
    }
}
