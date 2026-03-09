import Foundation
import SwiftData

@Model
final class PolicyMetrics {
    var id: UUID = UUID()
    var date: Date = Date()
    var accountID: UUID? = nil

    var totalApproved: Int = 0
    var totalDenied: Int = 0
    var totalAsked: Int = 0

    /// JSON: {"low": 10, "medium": 5, "high": 2, "critical": 0}
    var byRiskData: Data? = nil

    /// JSON: {"claude-code": 12, "desktop-commander": 5}
    var byAgentData: Data? = nil

    var avgRiskScore: Double = 0.0

    init() {
        self.id = UUID()
        self.date = Date()
    }

    // MARK: - Computed

    var totalDecisions: Int { totalApproved + totalDenied + totalAsked }

    var approvalRate: Double {
        guard totalDecisions > 0 else { return 0 }
        return Double(totalApproved) / Double(totalDecisions) * 100
    }

    var byRisk: [String: Int] {
        get {
            guard let data = byRiskData else { return [:] }
            return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
        }
        set {
            byRiskData = try? JSONEncoder().encode(newValue)
        }
    }

    var byAgent: [String: Int] {
        get {
            guard let data = byAgentData else { return [:] }
            return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
        }
        set {
            byAgentData = try? JSONEncoder().encode(newValue)
        }
    }
}
