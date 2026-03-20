import Foundation
import SwiftData

@Model
final class EmailDraft {
    var id: UUID = UUID()
    var accountID: UUID = UUID()
    var toAddressesData: Data = Data()
    var ccAddressesData: Data = Data()
    var bccAddressesData: Data = Data()
    var subject: String = ""
    var bodyText: String = ""
    var bodyHTML: String = ""
    var inReplyToMessageID: String = ""
    var threadID: String = ""
    var isDraft: Bool = true
    var isSent: Bool = false
    var sentAt: Date?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var draftAttachmentsData: Data? = nil

    var toAddresses: [String] {
        get { (try? JSONDecoder().decode([String].self, from: toAddressesData)) ?? [] }
        set { toAddressesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var ccAddresses: [String] {
        get { (try? JSONDecoder().decode([String].self, from: ccAddressesData)) ?? [] }
        set { ccAddressesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var bccAddresses: [String] {
        get { (try? JSONDecoder().decode([String].self, from: bccAddressesData)) ?? [] }
        set { bccAddressesData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    init(accountID: UUID) {
        self.id = UUID()
        self.accountID = accountID
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
