import Testing
@testable import Gus

struct SchedulingContextTests {
    // MARK: - Heavyweight

    @Test func allowsHeavyweightDuringOvernightAndNotBusy() {
        let ctx = SchedulingContext(isOvernightWindow: true, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == true)
    }

    @Test func allowsHeavyweightWhenIdleAndNotBusy() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: true, idleLevel: .idle,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == true)
    }

    @Test func deniesHeavyweightDuringMeeting() {
        let ctx = SchedulingContext(isOvernightWindow: true, isUserIdle: false, idleLevel: .active,
                                    isBusy: true, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == false)
    }

    @Test func deniesHeavyweightInPreMeetingBuffer() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: true, idleLevel: .idle,
                                    isBusy: false, isPreMeetingBuffer: true, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == false)
    }

    @Test func deniesHeavyweightWhenActiveAndNotOvernight() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsHeavyweight == false)
    }

    // MARK: - Moderate

    @Test func allowsModerateWhenNotBusyAndNotBuffer() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsModerate == true)
    }

    @Test func deniesModerateInMeeting() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: true, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsModerate == false)
    }

    @Test func deniesModerateInPreMeetingBuffer() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: true, isFocusBlock: false)
        #expect(ctx.allowsModerate == false)
    }

    // MARK: - Notifications

    @Test func allowsNotificationsWhenNotBusyAndNotFocus() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsNotifications == true)
    }

    @Test func deniesNotificationsInMeeting() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: true, isPreMeetingBuffer: false, isFocusBlock: false)
        #expect(ctx.allowsNotifications == false)
    }

    @Test func deniesNotificationsInFocusBlock() {
        let ctx = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                    isBusy: false, isPreMeetingBuffer: false, isFocusBlock: true)
        #expect(ctx.allowsNotifications == false)
    }

    // MARK: - Lightweight (always allowed)

    @Test func allowsLightweightAlways() {
        let busy = SchedulingContext(isOvernightWindow: false, isUserIdle: false, idleLevel: .active,
                                     isBusy: true, isPreMeetingBuffer: true, isFocusBlock: true)
        #expect(busy.allowsLightweight == true)
    }
}
