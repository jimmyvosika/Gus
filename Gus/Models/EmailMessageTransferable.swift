import SwiftUI
import UniformTypeIdentifiers

struct EmailMessageTransferable: Transferable, Codable, Sendable {
    let providerMessageID: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .gusEmailMessage)
    }
}

extension UTType {
    static let gusEmailMessage = UTType(exportedAs: "com.gus.email.message")
}
