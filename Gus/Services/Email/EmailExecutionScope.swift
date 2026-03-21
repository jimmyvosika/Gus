import Foundation

struct EmailExecutionScope: Sendable {
    let accountIDs: Set<UUID>
    let selectedProviderMessageID: String?
    let visibleProviderMessageIDs: Set<String>
    let folderName: String
}
