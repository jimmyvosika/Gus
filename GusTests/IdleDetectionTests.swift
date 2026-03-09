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

    @Test func serviceDefaultsToActive() {
        let service = IdleDetectionService()
        #expect(service.idleLevel == .active)
        #expect(service.isIdle == false)
        #expect(service.idleSeconds == 0)
    }

    @Test func serviceReportsIdleWhenBeyondThreshold() {
        let service = IdleDetectionService()
        service.thresholdMinutes = 5
        service.updateIdleState(secondsIdle: 301)
        #expect(service.isIdle == true)
        #expect(service.idleLevel == .idle)
    }

    @Test func serviceReportsDeepIdleAfter30Minutes() {
        let service = IdleDetectionService()
        service.updateIdleState(secondsIdle: 1801)
        #expect(service.idleLevel == .deepIdle)
    }

    @Test func serviceReportsActiveWhenBelowThreshold() {
        let service = IdleDetectionService()
        service.thresholdMinutes = 5
        service.updateIdleState(secondsIdle: 299)
        #expect(service.isIdle == false)
        #expect(service.idleLevel == .active)
    }

    @Test func thresholdDefaultsTo5Minutes() {
        let service = IdleDetectionService()
        #expect(service.thresholdMinutes == 5)
    }
}
