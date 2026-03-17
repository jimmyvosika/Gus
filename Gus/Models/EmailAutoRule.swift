import Foundation
import SwiftData

@Model
final class EmailAutoRule {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var matchType: String = "sender"
    var matchValue: String = ""
    var gusCategoryRaw: String = ""
    var isFullyAutonomous: Bool = false
    var isEnabled: Bool = true
    var createdAt: Date = Date()
    var promotedAt: Date? = nil

    var gusCategory: GusEmailCategory? {
        get { gusCategoryRaw.isEmpty ? nil : GusEmailCategory(rawValue: gusCategoryRaw) }
        set { gusCategoryRaw = newValue?.rawValue ?? "" }
    }

    init(accountID: UUID, matchType: String, matchValue: String, category: GusEmailCategory) {
        self.id = UUID()
        self.accountID = accountID
        self.matchType = matchType
        self.matchValue = matchValue.lowercased()
        self.gusCategoryRaw = category.rawValue
        self.createdAt = Date()
    }

    func matches(senderAddress: String) -> Bool {
        guard isEnabled else { return false }
        let addr = senderAddress.lowercased()
        switch matchType {
        case "sender":
            return addr == matchValue
        case "domain":
            let domain = addr.components(separatedBy: "@").last ?? ""
            return domain == matchValue
        default:
            return false
        }
    }

    func promote() {
        isFullyAutonomous = true
        promotedAt = Date()
    }
}
