import SwiftData
import Foundation

@Model
final class GUSEmailFilter {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = ""           // SF Symbol name, e.g. "tray.fill"
    var colorHex: String = ""       // e.g. "#4A8FFF"
    var filterType: String = ""     // "wellKnown" | "gusCategory" | "unread" | "starred"
    var categoryRaw: String = ""    // GusEmailCategory.rawValue when filterType == "gusCategory"
    var sortOrder: Int = 0
    var isBuiltIn: Bool = false     // built-ins cannot be deleted, only hidden

    init(name: String, icon: String, colorHex: String, filterType: String,
         categoryRaw: String = "", sortOrder: Int, isBuiltIn: Bool = false) {
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.filterType = filterType
        self.categoryRaw = categoryRaw
        self.sortOrder = sortOrder
        self.isBuiltIn = isBuiltIn
    }

    /// Seed the 4 built-in filters if none exist. Safe to call multiple times.
    static func seedDefaults(in context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<GUSEmailFilter>())) ?? []
        guard existing.isEmpty else { return }

        let defaults: [(name: String, icon: String, colorHex: String, filterType: String, categoryRaw: String, sortOrder: Int)] = [
            ("Inbox",       "tray.fill",   "#4A8FFF", "wellKnown",   "",             0),
            ("Newsletters", "newspaper",   "#FF9632", "gusCategory", "newsletters",  1),
            ("Orders",      "shippingbox", "#50C864", "gusCategory", "orders",       2),
            ("Starred",     "star.fill",   "#FFD032", "starred",     "",             3),
        ]
        for d in defaults {
            context.insert(GUSEmailFilter(name: d.name, icon: d.icon, colorHex: d.colorHex,
                                          filterType: d.filterType, categoryRaw: d.categoryRaw,
                                          sortOrder: d.sortOrder, isBuiltIn: true))
        }
        try? context.save()
    }
}
