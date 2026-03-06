import Foundation
import SwiftData

@Model
final class ProjectRules {
    var dayMask: Int
    var bucketMask: Int
    var preferBucketMask: Int
    var weekendPreferenceWeight: Double
    var enforcementModeRaw: String

    /// 42-byte bitmask: 7 days x 48 half-hour slots. Bit 1 = allowed.
    var allowedSlots: Data = Data()
    /// 42-byte bitmask: 7 days x 48 half-hour slots. Bit 1 = preferred (subset of allowed).
    var preferredSlots: Data = Data()

    var project: Project?

    var enforcementMode: EnforcementMode {
        get { EnforcementMode(rawValue: enforcementModeRaw) ?? .hard }
        set { enforcementModeRaw = newValue.rawValue }
    }

    init(
        dayMask: Int,
        bucketMask: Int,
        project: Project,
        preferBucketMask: Int = 0,
        weekendPreferenceWeight: Double = 1.0,
        enforcementMode: EnforcementMode = .hard
    ) {
        self.dayMask = dayMask
        self.bucketMask = bucketMask
        self.preferBucketMask = preferBucketMask
        self.weekendPreferenceWeight = weekendPreferenceWeight
        self.enforcementModeRaw = enforcementMode.rawValue
        self.project = project

        // Auto-migrate from bucket system to slot grid
        let migrated = ScheduleService.convertFromBuckets(
            dayMask: dayMask,
            bucketMask: bucketMask,
            preferBucketMask: preferBucketMask
        )
        self.allowedSlots = migrated.allowed
        self.preferredSlots = migrated.preferred
    }
}
