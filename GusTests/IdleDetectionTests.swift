import Foundation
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
        UserDefaults.standard.removeObject(forKey: "idle.thresholdMinutes")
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
        UserDefaults.standard.removeObject(forKey: "idle.thresholdMinutes")
        let service = IdleDetectionService()
        service.thresholdMinutes = 5
        service.updateIdleState(secondsIdle: 299)
        #expect(service.isIdle == false)
        #expect(service.idleLevel == .active)
    }

    @Test func thresholdDefaultsTo5Minutes() {
        UserDefaults.standard.removeObject(forKey: "idle.thresholdMinutes")
        let service = IdleDetectionService()
        #expect(service.thresholdMinutes == 5)
    }

    @Test func exactThresholdBoundaryIsIdle() {
        UserDefaults.standard.removeObject(forKey: "idle.thresholdMinutes")
        let service = IdleDetectionService()
        service.thresholdMinutes = 5
        service.updateIdleState(secondsIdle: 300) // exactly 5 minutes
        #expect(service.idleLevel == .idle)
        #expect(service.isIdle == true)
    }

    @Test func recoveryFromDeepIdleToActive() {
        let service = IdleDetectionService()
        service.updateIdleState(secondsIdle: 1801)
        #expect(service.idleLevel == .deepIdle)
        service.updateIdleState(secondsIdle: 0)
        #expect(service.idleLevel == .active)
        #expect(service.isIdle == false)
    }
}
