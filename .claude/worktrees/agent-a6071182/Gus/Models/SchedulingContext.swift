import Foundation

struct SchedulingContext: Sendable {
    let isOvernightWindow: Bool
    let isUserIdle: Bool
    let idleLevel: IdleLevel
    let isBusy: Bool
    let isPreMeetingBuffer: Bool
    let isFocusBlock: Bool

    var allowsHeavyweight: Bool {
        (isOvernightWindow || isUserIdle) && !isBusy && !isPreMeetingBuffer
    }

    var allowsModerate: Bool {
        !isBusy && !isPreMeetingBuffer
    }

    var allowsLightweight: Bool {
        true
    }

    var allowsNotifications: Bool {
        !isBusy && !isFocusBlock
    }
}
