import Foundation
import SwiftData

@Model
final class Week {
    var startDate: Date
    var endDate: Date
    var isCleared: Bool
    var clearedAt: Date?

    /// JSON-encoded array of skipped plan blocks: [{"dayOffset": 0, "projectID": "uuid-string"}]
    var planSkipsData: Data? = nil

    /// JSON-encoded ordering overrides: {"0": ["uuid-a", "uuid-b"], "2": ["uuid-c"]}
    var planOrderData: Data? = nil

    @Relationship(deleteRule: .cascade, inverse: \WeeklyOverride.week)
    var overrides: [WeeklyOverride]?

    init(startDate: Date, endDate: Date) {
        self.startDate = startDate
        self.endDate = endDate
        self.isCleared = false
        self.clearedAt = nil
    }
}

// MARK: - Plan Edit Helpers

struct PlanSkip: Codable, Equatable {
    let dayOffset: Int
    let projectID: String
}

extension Week {
    var planSkips: [PlanSkip] {
        get {
            guard let data = planSkipsData else { return [] }
            return (try? JSONDecoder().decode([PlanSkip].self, from: data)) ?? []
        }
        set {
            planSkipsData = try? JSONEncoder().encode(newValue)
        }
    }

    var planOrder: [Int: [String]] {
        get {
            guard let data = planOrderData else { return [:] }
            guard let raw = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
            var result: [Int: [String]] = [:]
            for (key, value) in raw {
                if let intKey = Int(key) { result[intKey] = value }
            }
            return result
        }
        set {
            var raw: [String: [String]] = [:]
            for (key, value) in newValue {
                raw[String(key)] = value
            }
            planOrderData = try? JSONEncoder().encode(raw)
        }
    }

    func isBlockSkipped(dayOffset: Int, projectID: UUID) -> Bool {
        planSkips.contains(PlanSkip(dayOffset: dayOffset, projectID: projectID.uuidString))
    }

    func addSkip(dayOffset: Int, projectID: UUID) {
        var skips = planSkips
        let skip = PlanSkip(dayOffset: dayOffset, projectID: projectID.uuidString)
        if !skips.contains(skip) {
            skips.append(skip)
            planSkips = skips
        }
    }

    func orderForDay(_ dayOffset: Int) -> [UUID]? {
        guard let order = planOrder[dayOffset] else { return nil }
        return order.compactMap { UUID(uuidString: $0) }
    }

    func setOrderForDay(_ dayOffset: Int, projectIDs: [UUID]) {
        var order = planOrder
        order[dayOffset] = projectIDs.map(\.uuidString)
        planOrder = order
    }
}
