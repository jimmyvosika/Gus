import Testing
import SwiftData
@testable import Gus

@Suite("EmailFolderTree")
struct EmailFolderTreeTests {
    @Test("childrenOf returns only direct children")
    @MainActor func testChildrenOf() throws {
        let container = try ModelContainer(for: EmailFolder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        let root1 = EmailFolder()
        root1.folderID = "root1"
        root1.parentFolderID = ""
        root1.displayName = "Inbox"

        let child1a = EmailFolder()
        child1a.folderID = "child1a"
        child1a.parentFolderID = "root1"
        child1a.displayName = "Q1"

        let root2 = EmailFolder()
        root2.folderID = "root2"
        root2.parentFolderID = ""
        root2.displayName = "Sent"

        ctx.insert(root1); ctx.insert(child1a); ctx.insert(root2)
        try ctx.save()

        let all = try ctx.fetch(FetchDescriptor<EmailFolder>())
        let childrenOfRoot1 = EmailFolderTreeView.children(of: "root1", in: all)
        #expect(childrenOfRoot1.count == 1)
        #expect(childrenOfRoot1[0].folderID == "child1a")

        let roots = EmailFolderTreeView.children(of: "", in: all)
        #expect(roots.count == 2)
    }

    @Test("children sorted alphabetically by displayName")
    @MainActor func testChildrenSortedAlphabetically() throws {
        let container = try ModelContainer(for: EmailFolder.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        let folderA = EmailFolder()
        folderA.folderID = "a"
        folderA.parentFolderID = ""
        folderA.displayName = "Zulu"

        let folderB = EmailFolder()
        folderB.folderID = "b"
        folderB.parentFolderID = ""
        folderB.displayName = "Alpha"

        ctx.insert(folderA); ctx.insert(folderB)
        try ctx.save()

        let all = try ctx.fetch(FetchDescriptor<EmailFolder>())
        let sorted = EmailFolderTreeView.children(of: "", in: all)
        #expect(sorted[0].displayName == "Alpha")
        #expect(sorted[1].displayName == "Zulu")
    }
}
