import Foundation
import SwiftData

@Model
final class ProjectRules {
    var dayMask: Int
    var bucketMask: Int
    var preferBucketMask: Int
    var weekendPreferenceWeight: Double
    var enforcementModeRaw: String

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
    }
}
