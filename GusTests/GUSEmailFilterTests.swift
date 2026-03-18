import Testing
import SwiftData
import Foundation
@testable import Gus

@Suite("GUSEmailFilter")
struct GUSEmailFilterTests {
    @Test("seeded filters have correct names and order")
    @MainActor func testSeedDefaults() throws {
        let container = try ModelContainer(for: GUSEmailFilter.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        GUSEmailFilter.seedDefaults(in: ctx)

        let desc = FetchDescriptor<GUSEmailFilter>(sortBy: [SortDescriptor(\.sortOrder)])
        let filters = try ctx.fetch(desc)
        #expect(filters.count == 4)
        #expect(filters[0].name == "Inbox")
        #expect(filters[0].filterType == "wellKnown")
        #expect(filters[1].name == "Newsletters")
        #expect(filters[1].filterType == "gusCategory")
        #expect(filters[2].name == "Orders")
        #expect(filters[3].name == "Starred")
        #expect(filters[3].filterType == "starred")
        #expect(filters[0].colorHex == "#4A8FFF")
        #expect(filters[1].colorHex == "#FF9632")
        #expect(filters[1].categoryRaw == "newsletters")
        #expect(filters[2].colorHex == "#50C864")
        #expect(filters[2].categoryRaw == "orders")
        #expect(filters[3].colorHex == "#FFD032")
    }

    @Test("seedDefaults is idempotent")
    @MainActor func testSeedIdempotent() throws {
        let container = try ModelContainer(for: GUSEmailFilter.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = ModelContext(container)

        GUSEmailFilter.seedDefaults(in: ctx)
        GUSEmailFilter.seedDefaults(in: ctx)

        let desc = FetchDescriptor<GUSEmailFilter>()
        let filters = try ctx.fetch(desc)
        #expect(filters.count == 4)
    }
}
