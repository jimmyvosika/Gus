import XCTest
import SwiftData
@testable import Gus

final class EmailFolderInitTests: XCTestCase {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            EmailAccount.self,
            EmailMessage.self,
            EmailFilterRule.self,
            EmailContact.self,
            EmailFolder.self,
            GUSEmailFilter.self,
        ])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testEnsureGusFoldersCreatesAllFive() async throws {
        let context = try makeContext()
        let folderService = EmailFolderService(modelContext: context)
        let accountID = UUID()

        // Production derives folder names from gusCategory filters (see EmailFolderService.ensureGusFoldersExist).
        let gusCategories: [(name: String, categoryRaw: String)] = [
            ("Junk", "junk"),
            ("Phishing", "phishing"),
            ("Newsletters", "newsletters"),
            ("Orders", "orders"),
            ("Offers", "offers"),
        ]
        for (idx, row) in gusCategories.enumerated() {
            context.insert(GUSEmailFilter(
                name: row.name,
                icon: "folder",
                colorHex: "#000000",
                filterType: "gusCategory",
                categoryRaw: row.categoryRaw,
                sortOrder: idx,
                isBuiltIn: true
            ))
        }
        try context.save()

        let mock = MockEmailProvider()
        mock.listFoldersResult = []
        var createCount = 0
        mock.createFolderHandler = { displayName, parentFolderID in
            createCount += 1
            return EmailFolderDTO(
                folderID: "folder-\(createCount)",
                displayName: displayName,
                parentFolderID: parentFolderID ?? "",
                totalItemCount: 0,
                unreadItemCount: 0
            )
        }

        await folderService.ensureGusFoldersExist(
            accountID: accountID,
            accessToken: "test-token",
            provider: mock
        )

        XCTAssertEqual(createCount, 5)

        let descriptor = FetchDescriptor<EmailFolder>(
            predicate: #Predicate { $0.accountID == accountID && $0.isGusManaged == true }
        )
        let folders = (try? context.fetch(descriptor)) ?? []
        XCTAssertEqual(folders.count, 5)

        let names = Set(folders.map(\.displayName))
        XCTAssertTrue(names.contains("GUS - Junk"))
        XCTAssertTrue(names.contains("GUS - Phishing"))
        XCTAssertTrue(names.contains("GUS - Newsletters"))
        XCTAssertTrue(names.contains("GUS - Orders"))
        XCTAssertTrue(names.contains("GUS - Offers"))
    }

    func testEnsureGusFoldersIsIdempotent() async throws {
        let context = try makeContext()
        let folderService = EmailFolderService(modelContext: context)
        let accountID = UUID()

        let mock = MockEmailProvider()
        mock.listFoldersResult = [
            EmailFolderDTO(folderID: "f1", displayName: "GUS - Junk", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
            EmailFolderDTO(folderID: "f2", displayName: "GUS - Phishing", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
            EmailFolderDTO(folderID: "f3", displayName: "GUS - Newsletters", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
            EmailFolderDTO(folderID: "f4", displayName: "GUS - Orders", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
            EmailFolderDTO(folderID: "f5", displayName: "GUS - Offers", parentFolderID: "", totalItemCount: 0, unreadItemCount: 0),
        ]

        var createCount = 0
        mock.createFolderHandler = { displayName, parentFolderID in
            createCount += 1
            return EmailFolderDTO(
                folderID: "new-\(createCount)",
                displayName: displayName,
                parentFolderID: parentFolderID ?? "",
                totalItemCount: 0,
                unreadItemCount: 0
            )
        }

        await folderService.ensureGusFoldersExist(
            accountID: accountID,
            accessToken: "test-token",
            provider: mock
        )

        XCTAssertEqual(createCount, 0)
    }
}
