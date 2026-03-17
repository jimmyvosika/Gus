import XCTest
import SwiftData
@testable import Gus

final class DeadManSwitchTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([EmergencyContact.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testEmergencyContactDefaults() throws {
        let context = try makeContext()
        let contact = EmergencyContact(name: "Jane", phone: "+15551234567")
        context.insert(contact)

        XCTAssertEqual(contact.name, "Jane")
        XCTAssertEqual(contact.phone, "+15551234567")
        XCTAssertEqual(contact.email, "")
        XCTAssertTrue(contact.isEnabled)
    }

    func testEmergencyContactDisable() throws {
        let context = try makeContext()
        let contact = EmergencyContact(name: "Jane", phone: "+15551234567")
        contact.isEnabled = false
        context.insert(contact)

        XCTAssertFalse(contact.isEnabled)
    }

    // MARK: - InteractionTracker

    func testInteractionTrackerRecordsTimestamp() {
        let tracker = InteractionTracker()
        let before = Date()
        tracker.recordInteraction()
        let after = Date()

        XCTAssertGreaterThanOrEqual(tracker.lastInteractionAt, before)
        XCTAssertLessThanOrEqual(tracker.lastInteractionAt, after)
    }

    func testInteractionTrackerPersistsAcrossInstances() {
        let key = "test.interactionTracker.lastInteraction"
        let tracker1 = InteractionTracker(userDefaultsKey: key)
        tracker1.recordInteraction()
        let recorded = tracker1.lastInteractionAt

        let tracker2 = InteractionTracker(userDefaultsKey: key)
        XCTAssertEqual(tracker2.lastInteractionAt.timeIntervalSinceReferenceDate, recorded.timeIntervalSinceReferenceDate, accuracy: 1.0)

        UserDefaults.standard.removeObject(forKey: key)
    }

    // MARK: - DeadManSwitch

    func testDeadManSwitchDoesNotTripWhenRecentInteraction() {
        let tracker = InteractionTracker()
        tracker.recordInteraction()
        let switch_ = DeadManSwitch(interactionTracker: tracker)
        switch_.inactivityThresholdHours = 48

        switch_.checkAndTrip()
        XCTAssertFalse(switch_.hasTripped)
    }

    func testDeadManSwitchTripsAfterThreshold() {
        let key = "test.dms.lastInteraction"
        UserDefaults.standard.set(Date().addingTimeInterval(-50 * 3600).timeIntervalSinceReferenceDate, forKey: key)
        let tracker = InteractionTracker(userDefaultsKey: key)
        let switch_ = DeadManSwitch(interactionTracker: tracker)
        switch_.inactivityThresholdHours = 48

        switch_.checkAndTrip()
        XCTAssertTrue(switch_.hasTripped)

        UserDefaults.standard.removeObject(forKey: key)
    }

    func testDeadManSwitchDoesNotTripWhenDisarmed() {
        let key = "test.dms.disarmed"
        UserDefaults.standard.set(Date().addingTimeInterval(-50 * 3600).timeIntervalSinceReferenceDate, forKey: key)
        let tracker = InteractionTracker(userDefaultsKey: key)
        let switch_ = DeadManSwitch(interactionTracker: tracker)
        switch_.isArmed = false
        switch_.inactivityThresholdHours = 48

        switch_.checkAndTrip()
        XCTAssertFalse(switch_.hasTripped)

        UserDefaults.standard.removeObject(forKey: key)
    }

    func testDeadManSwitchResetRestoresState() {
        let key = "test.dms.reset"
        UserDefaults.standard.set(Date().addingTimeInterval(-50 * 3600).timeIntervalSinceReferenceDate, forKey: key)
        let tracker = InteractionTracker(userDefaultsKey: key)
        let switch_ = DeadManSwitch(interactionTracker: tracker)
        switch_.inactivityThresholdHours = 48

        switch_.checkAndTrip()
        XCTAssertTrue(switch_.hasTripped)

        switch_.reset()
        XCTAssertFalse(switch_.hasTripped)
        XCTAssertTrue(switch_.isArmed)

        UserDefaults.standard.removeObject(forKey: key)
    }
}
