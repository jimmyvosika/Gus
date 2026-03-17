import Foundation

@Observable
final class InteractionTracker: @unchecked Sendable {
    private let userDefaultsKey: String

    init(userDefaultsKey: String = "gus.lastInteractionAt") {
        self.userDefaultsKey = userDefaultsKey
        if UserDefaults.standard.double(forKey: userDefaultsKey) == 0 {
            UserDefaults.standard.set(Date().timeIntervalSinceReferenceDate, forKey: userDefaultsKey)
        }
    }

    var lastInteractionAt: Date {
        let interval = UserDefaults.standard.double(forKey: userDefaultsKey)
        return interval > 0 ? Date(timeIntervalSinceReferenceDate: interval) : Date()
    }

    func recordInteraction() {
        UserDefaults.standard.set(Date().timeIntervalSinceReferenceDate, forKey: userDefaultsKey)
    }
}
