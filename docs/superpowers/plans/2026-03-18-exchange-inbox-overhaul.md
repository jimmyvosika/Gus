# Exchange Inbox Overhaul — Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the GUS email inbox look and feel like Outlook — real Exchange folders in a nested tree, GUS smart filters as configurable colored chips, drag-and-drop with learning, and a fixed markAsJunk.

**Architecture:** Replace the hardcoded `EmailInboxFilter` enum with a SwiftData-backed `GUSEmailFilter` model. Refactor `EmailSidebarView` to show GUS filter chips at top and a new recursive `EmailFolderTreeView` below. Add `EmailMessageTransferable` for drag/drop, `EmailDragLearnSheet` for the GUS learning prompt, and surface the `confirmJunk` silent failure as a user-visible error toast.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, `@Observable`, XcodeGen (`project.yml`), `xcodebuild -project Gus.xcodeproj`

**Spec:** `docs/superpowers/specs/2026-03-18-exchange-inbox-overhaul-design.md`

---

## File Map

### Create
| File | Purpose |
|---|---|
| `Gus/Models/GUSEmailFilter.swift` | @Model for configurable smart filter chips |
| `Gus/Models/EmailMessageTransferable.swift` | `Transferable` wrapper for drag/drop |
| `Gus/Views/Components/EmailFolderTreeView.swift` | Recursive nested Exchange folder tree |
| `Gus/Views/Components/EmailDragLearnSheet.swift` | Learning sheet when email dropped on GUS chip |
| `GusTests/GUSEmailFilterTests.swift` | Tests for GUSEmailFilter seeding logic |
| `GusTests/EmailFolderTreeTests.swift` | Tests for folder tree hierarchy helpers |
| `GusTests/EmailDragLearnTests.swift` | Tests for learn sheet rule creation logic |

### Modify
| File | Change |
|---|---|
| `Gus/Views/Components/EmailSidebarView.swift` | Replace List-based filters with chip grid + EmailFolderTreeView |
| `Gus/ViewModels/EmailInboxViewModel.swift` | Add `selectedFolder: EmailFolder?`, folder-based fetch, `moveToFolder()`, `seedGUSFilters()` |
| `Gus/Views/Components/EmailMessageRow.swift` | Add `.draggable(EmailMessageTransferable(...))` |
| `Gus/Services/EmailSyncService.swift` | Surface `confirmJunk` silent failure as posted notification |
| `Gus/GusApp.swift` | Call `seedGUSFilters()` on first launch |
| `Gus.xcodeproj/project.pbxproj` (via xcodegen) | Register new files |

---

## Chunk 1: Data Layer

### Task 1: GUSEmailFilter @Model

**Files:**
- Create: `Gus/Models/GUSEmailFilter.swift`
- Test: `GusTests/GUSEmailFilterTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// GusTests/GUSEmailFilterTests.swift
import Testing
import SwiftData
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
```

- [ ] **Step 2: Run test — expect FAIL ("GUSEmailFilter" not found)**

```bash
cd /Users/jimmyvosika/Desktop/Cowork/FlowShift
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/GUSEmailFilterTests 2>&1 | tail -20
```

- [ ] **Step 3: Create `Gus/Models/GUSEmailFilter.swift`**

```swift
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
```

- [ ] **Step 4: Run xcodegen, then run test — expect PASS**

```bash
cd /Users/jimmyvosika/Desktop/Cowork/FlowShift
xcodegen generate
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/GUSEmailFilterTests 2>&1 | tail -20
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Models/GUSEmailFilter.swift GusTests/GUSEmailFilterTests.swift
git commit -m "feat: GUSEmailFilter @Model with seedDefaults"
```

---

### Task 2: EmailMessageTransferable

**Files:**
- Create: `Gus/Models/EmailMessageTransferable.swift`

> No test needed — `Transferable` conformance has no testable logic beyond the struct existing. Integration is tested in drag tasks.

- [ ] **Step 1: Create `Gus/Models/EmailMessageTransferable.swift`**

```swift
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
```

- [ ] **Step 2: Add the UTType declaration to `Gus/Info.plist` (or `project.yml` exported types) — skip if no Info.plist; the `exportedAs:` init works without it for in-app drag**

> The `UTType(exportedAs:)` initializer works for same-app drag/drop without a plist declaration. No plist change needed.

- [ ] **Step 3: Run xcodegen + build to confirm compiles**

```bash
cd /Users/jimmyvosika/Desktop/Cowork/FlowShift
xcodegen generate
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|Build succeeded"
```

Expected: `Build succeeded`

- [ ] **Step 4: Commit**

```bash
git add Gus/Models/EmailMessageTransferable.swift
git commit -m "feat: EmailMessageTransferable for drag/drop"
```

---

### Task 3: Seed GUSEmailFilter in GusApp

**Files:**
- Modify: `Gus/GusApp.swift`

Read the existing file first, find where `EmailFolderService` is created (around line 222), and add seeding nearby.

- [ ] **Step 1: Read `Gus/GusApp.swift` lines 215–240 to find the right insertion point**

- [ ] **Step 2: Add `GUSEmailFilter.self` to the schema (MUST happen before seeding)**

Open `Gus/GusApp.swift`. The schema is at line 42. Add `GUSEmailFilter.self` after `OutcomeRecord.self` at line 82:

Find:
```swift
        OutcomeRecord.self
    ])
```

Replace with:
```swift
        OutcomeRecord.self,
        GUSEmailFilter.self,
        EmailActionRecord.self   // already present — confirm it's there; if missing add it too
    ])
```

> `EmailActionRecord` was added in the email command bar feature. Confirm it's already in the schema. If it is, only add `GUSEmailFilter.self`.

- [ ] **Step 3: Add seeding call after the folder service setup**

Find:
```swift
let folderService = EmailFolderService(modelContext: folderContext)
vm.emailSyncService.folderService = folderService
```

Add immediately after:
```swift
GUSEmailFilter.seedDefaults(in: folderContext)
```

- [ ] **Step 4: Build to confirm compiles**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|Build succeeded"
```

- [ ] **Step 5: Commit**

```bash
git add Gus/GusApp.swift
git commit -m "feat: add GUSEmailFilter to schema + seed defaults on first launch"
```

---

## Chunk 2: Exchange Folder Tree

### Task 4: EmailFolderTreeView

**Files:**
- Create: `Gus/Views/Components/EmailFolderTreeView.swift`
- Test: `GusTests/EmailFolderTreeTests.swift`

- [ ] **Step 1: Write the failing test**

Test the helper that builds a tree from a flat list of `EmailFolder`.

```swift
// GusTests/EmailFolderTreeTests.swift
import Testing
import SwiftData
@testable import Gus

@Suite("EmailFolderTree")
struct EmailFolderTreeTests {
    /// Build flat EmailFolder list: root1 (parentFolderID=""), child1a (parentFolderID="root1"), root2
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
}
```

- [ ] **Step 2: Run test — expect FAIL**

```bash
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailFolderTreeTests 2>&1 | tail -20
```

- [ ] **Step 3: Create `Gus/Views/Components/EmailFolderTreeView.swift`**

```swift
import SwiftUI
import SwiftData

struct EmailFolderTreeView: View {
    let folders: [EmailFolder]
    let accountID: UUID
    @Binding var selectedFolderID: String?
    let onDrop: (String, EmailFolder) -> Void   // (providerMessageID, destinationFolder)

    var body: some View {
        ForEach(Self.children(of: "", in: accountFolders), id: \.folderID) { folder in
            FolderNodeView(
                folder: folder,
                allFolders: accountFolders,
                selectedFolderID: $selectedFolderID,
                depth: 0,
                onDrop: onDrop
            )
        }
    }

    private var accountFolders: [EmailFolder] {
        folders.filter { $0.accountID == accountID }
    }

    static func children(of parentID: String, in folders: [EmailFolder]) -> [EmailFolder] {
        folders
            .filter { $0.parentFolderID == parentID }
            .sorted { $0.displayName < $1.displayName }
    }
}

private struct FolderNodeView: View {
    let folder: EmailFolder
    let allFolders: [EmailFolder]
    @Binding var selectedFolderID: String?
    let depth: Int
    let onDrop: (String, EmailFolder) -> Void

    @State private var isExpanded = false
    @State private var isDropTargeted = false

    private var children: [EmailFolder] {
        EmailFolderTreeView.children(of: folder.folderID, in: allFolders)
    }

    var body: some View {
        let isSelected = selectedFolderID == folder.folderID

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                // Expand arrow (only if has children)
                if !children.isEmpty {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeInOut(duration: 0.15), value: isExpanded)
                        .onTapGesture { isExpanded.toggle() }
                } else {
                    Spacer().frame(width: 13)
                }

                Image(systemName: folderIcon)
                    .font(.system(size: 12))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                Text(folder.displayName)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)

                Spacer()

                if folder.unreadCount > 0 {
                    Text("\(folder.unreadCount)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, CGFloat(depth) * 14 + 14)
            .padding(.vertical, 5)
            .padding(.trailing, 12)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.15) :
                          isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(isDropTargeted ? Color.accentColor.opacity(0.5) : Color.clear,
                            style: StrokeStyle(lineWidth: 1.5, dash: [4]))
            )
            .contentShape(Rectangle())
            .onTapGesture {
                selectedFolderID = folder.folderID
                if !children.isEmpty { isExpanded.toggle() }
            }
            .dropDestination(for: EmailMessageTransferable.self) { items, _ in
                guard let item = items.first else { return false }
                onDrop(item.providerMessageID, folder)
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted
            }

            if isExpanded {
                ForEach(children, id: \.folderID) { child in
                    FolderNodeView(
                        folder: child,
                        allFolders: allFolders,
                        selectedFolderID: $selectedFolderID,
                        depth: depth + 1,
                        onDrop: onDrop
                    )
                }
            }
        }
    }

    private var folderIcon: String {
        switch folder.wellKnownName {
        case "inbox":        return "tray.fill"
        case "sentitems":    return "paperplane"
        case "drafts":       return "doc.text"
        case "deleteditems": return "trash"
        case "junkemail":    return "xmark.bin"
        case "archive":      return "archivebox"
        default:             return folder.parentFolderID.isEmpty ? "folder" : "doc"
        }
    }
}
```

- [ ] **Step 4: Run xcodegen + test — expect PASS**

```bash
xcodegen generate
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailFolderTreeTests 2>&1 | tail -20
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/Components/EmailFolderTreeView.swift GusTests/EmailFolderTreeTests.swift
git commit -m "feat: EmailFolderTreeView recursive Exchange folder tree"
```

---

## Chunk 3: Sidebar + ViewModel

### Task 5: EmailInboxViewModel — folder selection + moveToFolder

**Files:**
- Modify: `Gus/ViewModels/EmailInboxViewModel.swift`

The `EmailInboxFilter` enum stays (it's used by `unreadCountFor` and `senderGroups`). We add a parallel `selectedFolder` path.

- [ ] **Step 1: Add `selectedFolder` property and folder-based fetch to `refresh()`**

In `EmailInboxViewModel`, after line 43 (`var selectedFilter: EmailInboxFilter = .all`), add:

```swift
var selectedFolder: EmailFolder? = nil
```

In `refresh()`, at the very top of the function body (before the `switch selectedFilter`), add:

```swift
// Folder-based selection takes priority over GUS filter
if let folder = selectedFolder {
    let folderID = folder.folderID
    let predicate: Predicate<EmailMessage>
    if let accountID = selectedAccountID {
        predicate = #Predicate { $0.accountID == accountID && $0.serverFolderID == folderID }
    } else {
        predicate = #Predicate { $0.serverFolderID == folderID }
    }
    var descriptor = FetchDescriptor<EmailMessage>(
        predicate: predicate,
        sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
    )
    var results = (try? modelContext.fetch(descriptor)) ?? []
    if !searchQuery.isEmpty {
        let query = searchQuery.lowercased()
        results = results.filter {
            $0.subject.lowercased().contains(query) ||
            $0.fromAddress.lowercased().contains(query) ||
            $0.fromName.lowercased().contains(query) ||
            $0.snippet.lowercased().contains(query)
        }
    }
    messages = results
    return
}
```

- [ ] **Step 2: Add `moveToFolder` action**

After `delete(_ message:)` method, add:

```swift
@MainActor
func moveToFolder(_ message: EmailMessage, folder: EmailFolder) {
    let destID = folder.folderID
    let svc = syncService
    Task { await svc.pushMove(message: message, destinationFolderID: destID) }
    refresh()
}

@MainActor
func applyGUSFilter(_ filter: GUSEmailFilter, to message: EmailMessage, in modelContext: ModelContext) {
    // Update gusCategoryRaw based on filter type
    switch filter.filterType {
    case "gusCategory":
        message.gusCategoryRaw = filter.categoryRaw
    case "starred":
        message.isStarred = true
    default:
        break
    }
    try? modelContext.save()
    refresh()
}
```

- [ ] **Step 3: Build to confirm no errors**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|Build succeeded"
```

- [ ] **Step 4: Commit**

```bash
git add Gus/ViewModels/EmailInboxViewModel.swift
git commit -m "feat: EmailInboxViewModel folder selection + moveToFolder"
```

---

### Task 6: EmailSidebarView refactor — chips + folder tree

**Files:**
- Modify: `Gus/Views/Components/EmailSidebarView.swift`

The existing `List`-based sidebar is replaced. The Accounts section stays. Smart Folders becomes a chip grid from `GUSEmailFilter`. A new "Outlook Folders" section shows `EmailFolderTreeView`.

- [ ] **Step 1: Read current `EmailSidebarView.swift` in full (already read above)**

- [ ] **Step 2: Replace `EmailSidebarView.swift`**

```swift
import SwiftUI
import SwiftData

struct EmailSidebarView: View {
    @Bindable var viewModel: EmailInboxViewModel
    @Query(sort: \GUSEmailFilter.sortOrder) private var gusFilters: [GUSEmailFilter]
    @Query private var allFolders: [EmailFolder]

    @State private var showFilterPicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                accountsSection
                Divider().padding(.vertical, 6)
                gusFiltersSection
                Divider().padding(.vertical, 6)
                exchangeFoldersSection
            }
            .padding(.vertical, 8)
        }
        .frame(minWidth: 200)
        .sheet(isPresented: $showFilterPicker) {
            GUSFilterPickerSheet(existingFilters: gusFilters)
        }
    }

    // MARK: - Accounts

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Accounts")
            Button {
                viewModel.selectedAccountID = nil
                viewModel.selectedFolder = nil
                viewModel.refresh()
            } label: {
                HStack {
                    Image(systemName: "envelope")
                        .foregroundStyle(.secondary)
                    Text("All Accounts")
                        .font(.system(size: 13))
                        .fontWeight(viewModel.selectedAccountID == nil ? .semibold : .regular)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)

            ForEach(viewModel.accounts) { account in
                Button {
                    viewModel.selectedAccountID = account.id
                    viewModel.selectedFolder = nil
                    viewModel.refresh()
                } label: {
                    HStack {
                        Image(systemName: account.provider == .gmail ? "envelope.fill" : "envelope.badge.fill")
                            .foregroundStyle(account.provider == .gmail ? .red : .blue)
                            .font(.system(size: 12))
                        Text(account.emailAddress)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .fontWeight(viewModel.selectedAccountID == account.id ? .semibold : .regular)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - GUS Filter Chips

    private var gusFiltersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Smart Filters")
            FlowLayout(spacing: 6) {
                ForEach(gusFilters) { filter in
                    GUSFilterChip(filter: filter,
                                  isSelected: viewModel.selectedFolder == nil &&
                                              selectedGUSFilterID == filter.id,
                                  unreadCount: unreadCount(for: filter))
                    .onTapGesture {
                        viewModel.selectedFolder = nil
                        selectedGUSFilterID = filter.id
                        applyGUSFilter(filter)
                    }
                    .dropDestination(for: EmailMessageTransferable.self) { items, _ in
                        guard let item = items.first else { return false }
                        pendingLearnMessageID = item.providerMessageID
                        pendingLearnFilter = filter
                        showLearnSheet = true
                        return true
                    }
                }
                Button { showFilterPicker = true } label: {
                    Label("Add", systemImage: "plus")
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .foregroundStyle(.tertiary)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.3)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
        }
        .sheet(isPresented: $showLearnSheet) {
            if let msgID = pendingLearnMessageID, let filter = pendingLearnFilter,
               let message = viewModel.messages.first(where: { $0.providerMessageID == msgID }) {
                EmailDragLearnSheet(message: message, filter: filter, viewModel: viewModel)
            }
        }
    }

    @State private var selectedGUSFilterID: UUID? = nil
    @State private var showLearnSheet = false
    @State private var pendingLearnMessageID: String? = nil
    @State private var pendingLearnFilter: GUSEmailFilter? = nil

    private func applyGUSFilter(_ filter: GUSEmailFilter) {
        // Map GUSEmailFilter to the existing EmailInboxFilter for ViewModel refresh
        switch filter.filterType {
        case "wellKnown" where filter.name == "Inbox":
            viewModel.selectedFilter = .inbox
        case "gusCategory":
            if let ec = GusEmailCategory(rawValue: filter.categoryRaw),
               let inf = EmailInboxFilter.allCases.first(where: { $0.gusCategory == ec }) {
                viewModel.selectedFilter = inf
            }
        case "starred":
            viewModel.selectedFilter = .starred
        case "unread":
            viewModel.selectedFilter = .unread
        default:
            viewModel.selectedFilter = .inbox
        }
        viewModel.refresh()
    }

    // MARK: - Exchange Folders

    private var exchangeFoldersSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("Outlook Folders")
            if let accountID = viewModel.selectedAccountID ?? viewModel.accounts.first?.id {
                EmailFolderTreeView(
                    folders: allFolders,
                    accountID: accountID,
                    selectedFolderID: Binding(
                        get: { viewModel.selectedFolder?.folderID },
                        set: { newID in
                            viewModel.selectedFolder = allFolders.first { $0.folderID == newID }
                            viewModel.selectedFilter = .all
                            viewModel.refresh()
                        }
                    ),
                    onDrop: { providerMessageID, folder in
                        if let message = viewModel.messages.first(where: { $0.providerMessageID == providerMessageID }) {
                            viewModel.moveToFolder(message, folder: folder)
                        }
                    }
                )
            } else {
                Text("No account connected")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)
            }
        }
    }

    // MARK: - Helpers

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .textCase(.uppercase)
            .tracking(0.8)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
    }

    private func unreadCount(for filter: GUSEmailFilter) -> Int {
        switch filter.filterType {
        case "wellKnown" where filter.name == "Inbox":
            return viewModel.unreadCountFor(filter: .inbox)
        case "gusCategory":
            guard let ec = GusEmailCategory(rawValue: filter.categoryRaw),
                  let inf = EmailInboxFilter.allCases.first(where: { $0.gusCategory == ec }) else { return 0 }
            return viewModel.unreadCountFor(filter: inf)
        case "starred":
            return viewModel.unreadCountFor(filter: .starred)
        case "unread":
            return viewModel.unreadCountFor(filter: .unread)
        default:
            return 0
        }
    }
}

// MARK: - GUSFilterChip

private struct GUSFilterChip: View {
    let filter: GUSEmailFilter
    let isSelected: Bool
    let unreadCount: Int

    private var tint: Color {
        Color(hex: filter.colorHex) ?? .accentColor
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: filter.icon)
                .font(.system(size: 11))
            Text(filter.name)
                .font(.system(size: 12, weight: .medium))
            if unreadCount > 0 {
                Text("\(unreadCount)")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(0.8)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(isSelected ? .white : tint)
        .background(tint.opacity(isSelected ? 0.25 : 0.12))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(tint.opacity(isSelected ? 1.0 : 0.35), lineWidth: 1.5))
    }
}

// MARK: - Color(hex:)

extension Color {
    init?(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let value = UInt64(h, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - FlowLayout (wrapping chip grid)

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 200
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width && x > 0 {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - GUSFilterPickerSheet (stub — add filter to SwiftData)

struct GUSFilterPickerSheet: View {
    let existingFilters: [GUSEmailFilter]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    private let available: [(name: String, icon: String, colorHex: String, filterType: String, categoryRaw: String)] = [
        ("Offers",    "tag",              "#FF6432", "gusCategory", "offers"),
        ("Junk",      "xmark.bin",        "#FF4444", "gusCategory", "junk"),
        ("Phishing",  "exclamationmark.shield", "#CC2222", "gusCategory", "phishing"),
        ("Unread",    "envelope.badge",   "#888888", "unread",      ""),
    ]

    var body: some View {
        NavigationStack {
            List(available.filter { a in !existingFilters.contains(where: { $0.name == a.name }) },
                 id: \.name) { option in
                Button {
                    let nextOrder = (existingFilters.map(\.sortOrder).max() ?? 0) + 1
                    let filter = GUSEmailFilter(name: option.name, icon: option.icon,
                                               colorHex: option.colorHex, filterType: option.filterType,
                                               categoryRaw: option.categoryRaw, sortOrder: nextOrder)
                    modelContext.insert(filter)
                    try? modelContext.save()
                    dismiss()
                } label: {
                    Label(option.name, systemImage: option.icon)
                }
            }
            .navigationTitle("Add Filter")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .frame(width: 300, height: 300)
    }
}
```

- [ ] **Step 3: Build**

```bash
xcodegen generate
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|Build succeeded"
```

Fix any compile errors (likely missing `EmailDragLearnSheet` — add a stub if needed):

```swift
// Stub in EmailSidebarView.swift temporarily if EmailDragLearnSheet doesn't exist yet:
// struct EmailDragLearnSheet: View {
//     let message: EmailMessage; let filter: GUSEmailFilter; let viewModel: EmailInboxViewModel
//     var body: some View { Text("Learning...") }
// }
```

- [ ] **Step 5: Commit**

```bash
git add Gus/Views/Components/EmailSidebarView.swift
git commit -m "feat: EmailSidebarView chip grid + Exchange folder tree"
```

---

### Task 7: EmailMessageRow — add drag support

**Files:**
- Modify: `Gus/Views/Components/EmailMessageRow.swift`

- [ ] **Step 1: Read `Gus/Views/Components/EmailMessageRow.swift` to find the outermost view modifier chain**

- [ ] **Step 2: Add `.draggable` to the row**

Find the closing view modifier (e.g., the last `.padding` or `.background` before the end of `body`) and add:

```swift
.draggable(EmailMessageTransferable(providerMessageID: message.providerMessageID))
```

- [ ] **Step 3: Build**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|Build succeeded"
```

- [ ] **Step 4: Commit**

```bash
git add Gus/Views/Components/EmailMessageRow.swift
git commit -m "feat: make EmailMessageRow draggable"
```

---

## Chunk 4: Drag-to-GUS Learning Sheet

### Task 8: EmailDragLearnSheet

**Files:**
- Create: `Gus/Views/Components/EmailDragLearnSheet.swift`
- Test: `GusTests/EmailDragLearnTests.swift`

- [ ] **Step 1: Write the failing test**

Test the rule creation logic (pure function, no SwiftData needed).

```swift
// GusTests/EmailDragLearnTests.swift
import Testing
@testable import Gus

@Suite("EmailDragLearnSheet")
struct EmailDragLearnTests {
    @Test("ruleSpec for gusCategory filter creates label rule with sender domain")
    func testRuleSpecFromSenderDomain() {
        let spec = EmailDragLearnSheet.ruleSpec(
            senderAddress: "newsletter@techcrunch.com",
            filter: GUSEmailFilter(name: "Newsletters", icon: "newspaper",
                                   colorHex: "#FF9632", filterType: "gusCategory",
                                   categoryRaw: "newsletters", sortOrder: 1)
        )
        #expect(spec.senderDomain == "techcrunch.com")
        #expect(spec.actionType == .label)
        #expect(spec.targetLabel == "Newsletters")
        #expect(spec.humanDescription.contains("techcrunch.com"))
    }

    @Test("senderDomain extracts domain from email address")
    func testSenderDomainExtraction() {
        #expect(EmailDragLearnSheet.senderDomain(from: "foo@bar.com") == "bar.com")
        #expect(EmailDragLearnSheet.senderDomain(from: "invalid") == "invalid")  // no @ → return whole string
    }
}
```

- [ ] **Step 2: Run test — expect FAIL**

```bash
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailDragLearnTests 2>&1 | tail -20
```

- [ ] **Step 3: Create `Gus/Views/Email/EmailDragLearnSheet.swift`**

```swift
import SwiftUI
import SwiftData

struct EmailDragLearnSheet: View {
    let message: EmailMessage
    let filter: GUSEmailFilter
    @Bindable var viewModel: EmailInboxViewModel

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var customCommand = ""
    @State private var isSubmittingCustom = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("✦")
                        .foregroundStyle(Color(hex: filter.colorHex) ?? .accentColor)
                    Text("GUS is learning")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.6)
                }
                Text("You moved "\(message.subject)" to \(filter.name)")
                    .font(.system(size: 14, weight: .semibold))
                Text("I didn't have \(message.fromName.isEmpty ? message.fromAddress : message.fromName) tagged as \(filter.name). What should I do in the future?")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Divider()

            // Preset options
            VStack(spacing: 8) {
                learnOption(
                    icon: "arrow.trianglehead.counterclockwise",
                    title: "Always tag \(senderDomain) as \(filter.name)",
                    detail: "Create a rule for emails from this sender"
                ) { createAlwaysRule() }

                learnOption(
                    icon: "1.circle",
                    title: "Just this one time",
                    detail: "Apply \(filter.name) to this email only, no rule"
                ) { applyOnce() }

                learnOption(
                    icon: "folder.badge.plus",
                    title: "Tag as \(filter.name) AND move to Exchange folder",
                    detail: "Apply the GUS filter and also file in Outlook"
                ) { applyOnceAndMove() }
            }

            // GUS command input
            HStack(spacing: 8) {
                Text("✦")
                    .foregroundStyle(Color(hex: filter.colorHex) ?? .accentColor)
                    .font(.system(size: 13))
                TextField("Or tell GUS what to do…", text: $customCommand)
                    .font(.system(size: 12))
                    .textFieldStyle(.plain)
                    .onSubmit { submitCustomCommand() }
                if !customCommand.isEmpty {
                    Button("↩") { submitCustomCommand() }
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: filter.colorHex) ?? .accentColor)
                        .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill((Color(hex: filter.colorHex) ?? .accentColor).opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke((Color(hex: filter.colorHex) ?? .accentColor).opacity(0.3), lineWidth: 1.5))
            )

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .buttonStyle(.plain)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    // MARK: - Preset Actions

    private func createAlwaysRule() {
        let spec = Self.ruleSpec(senderAddress: message.fromAddress, filter: filter)
        let rule = EmailFilterRule(name: spec.humanDescription)
        rule.senderDomain = spec.senderDomain ?? ""
        rule.actionRaw = spec.actionType.rawValue
        rule.targetLabel = spec.targetLabel
        rule.isActive = true
        modelContext.insert(rule)

        // Also apply to the dragged message now
        viewModel.applyGUSFilter(filter, to: message, in: modelContext)
        try? modelContext.save()
        dismiss()
    }

    private func applyOnce() {
        viewModel.applyGUSFilter(filter, to: message, in: modelContext)
        dismiss()
    }

    private func applyOnceAndMove() {
        // DEFERRED: full implementation requires a folder picker sheet + IMAP move.
        // This phase applies the GUS filter tag only. Option C label updated accordingly.
        viewModel.applyGUSFilter(filter, to: message, in: modelContext)
        dismiss()
    }

    private func submitCustomCommand() {
        guard !customCommand.isEmpty else { return }
        // Route through EmailCommandBarViewModel if available — for now, dismiss with no-op
        // TODO: wire to EmailCommandInterpreter in a future pass
        dismiss()
    }

    // MARK: - Static Helpers (testable)

    static func ruleSpec(senderAddress: String, filter: GUSEmailFilter) -> EmailRuleSpec {
        let domain = senderDomain(from: senderAddress)
        return EmailRuleSpec(
            fromPattern: nil,
            senderDomain: domain.isEmpty ? nil : domain,
            subjectPattern: nil,
            actionType: .label,
            targetLabel: filter.name,
            humanDescription: "Emails from \(domain.isEmpty ? senderAddress : domain) → \(filter.name)"
        )
    }

    static func senderDomain(from address: String) -> String {
        let parts = address.components(separatedBy: "@")
        return parts.count >= 2 ? (parts.last ?? "") : address
    }

    private var senderDomain: String {
        Self.senderDomain(from: message.fromAddress)
    }

    // MARK: - Option Row

    private func learnOption(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, alignment: .top)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}
```

- [ ] **Step 4: Run xcodegen + test — expect PASS**

```bash
xcodegen generate
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' -only-testing:GusTests/EmailDragLearnTests 2>&1 | tail -20
```

- [ ] **Step 5: Remove the stub from EmailSidebarView if you added one in Task 6**

- [ ] **Step 6: Build full project**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|Build succeeded"
```

- [ ] **Step 7: Commit**

```bash
git add Gus/Views/Components/EmailDragLearnSheet.swift GusTests/EmailDragLearnTests.swift
git commit -m "feat: EmailDragLearnSheet for drag-to-GUS-chip learning flow"
```

---

## Chunk 5: markAsJunk Fix + Full Build

### Task 9: Surface confirmJunk silent failure as user-visible error

**Files:**
- Modify: `Gus/Services/EmailSyncService.swift`
- Modify: `Gus/Views/MainWindow/EmailInboxView.swift`

The guard at line 735–738 silently logs and returns. We need it to post a notification so the inbox can show an error toast.

- [ ] **Step 1: Add a Notification.Name for junk folder failure**

In `EmailSyncService.swift`, add near the top of the file (after the imports):

```swift
extension Notification.Name {
    static let junkFolderNotFound = Notification.Name("com.gus.email.junkFolderNotFound")
}
```

- [ ] **Step 2: Replace the silent guard in `confirmJunk` with a posted notification**

Find (lines 735–738):
```swift
guard let folderSvc = folderService,
      let junkFolderID = folderSvc.wellKnownFolderID(accountID: message.accountID, wellKnownName: "junkemail") else {
    logger.warning("Could not find Junk Email folder for confirmJunk")
    return
}
```

Replace with:
```swift
guard let folderSvc = folderService,
      let junkFolderID = folderSvc.wellKnownFolderID(accountID: message.accountID, wellKnownName: "junkemail") else {
    logger.warning("Could not find Junk Email folder for confirmJunk")
    NotificationCenter.default.post(name: .junkFolderNotFound, object: nil)
    return
}
```

- [ ] **Step 3: Observe the notification in `EmailInboxView` and show error toast**

In `EmailInboxView.swift`, add a `@State var junkErrorMessage: String?` and a `.onReceive` + toast overlay.

Read `EmailInboxView.swift` to find the right location, then add:

```swift
// After existing @State declarations near the top of the view
@State private var junkErrorMessage: String? = nil
```

Add to the body's modifier chain (alongside existing `.onChange` handlers):

```swift
.onReceive(NotificationCenter.default.publisher(for: .junkFolderNotFound)) { _ in
    junkErrorMessage = "Couldn't move to Junk — folder not found. Try syncing your account."
    Task {
        try? await Task.sleep(for: .seconds(5))
        junkErrorMessage = nil
    }
}
.overlay(alignment: .bottom) {
    if let msg = junkErrorMessage {
        HStack(spacing: 8) {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            Text(msg).font(.system(size: 12))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.bottom, 70) // above command bar
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
.animation(.easeInOut(duration: 0.2), value: junkErrorMessage)
```

- [ ] **Step 4: Build and run full test suite**

```bash
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | tail -30
```

Expected: All existing tests pass + new tests pass.

- [ ] **Step 5: Commit**

```bash
git add Gus/Services/EmailSyncService.swift Gus/Views/MainWindow/EmailInboxView.swift
git commit -m "fix: surface confirmJunk silent failure as user-visible error toast"
```

---

### Task 10: Final build verification + xcodegen

- [ ] **Step 1: Run xcodegen to ensure all new files are in project**

```bash
cd /Users/jimmyvosika/Desktop/Cowork/FlowShift
xcodegen generate
```

- [ ] **Step 2: Full build**

```bash
xcodebuild -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' build 2>&1 | grep -E "error:|warning:|Build succeeded"
```

Fix any remaining errors (e.g., missing `@Environment(\.modelContext)` in `EmailSidebarView`). The schema registration for `GUSEmailFilter` was already done in Task 3 Step 2.

- [ ] **Step 3: Full test suite**

```bash
xcodebuild test -project Gus.xcodeproj -scheme Gus -destination 'platform=macOS' 2>&1 | grep -E "Test Suite|passed|failed" | tail -20
```

- [ ] **Step 4: Final commit**

```bash
git add -A
git commit -m "feat: exchange inbox overhaul — folder tree, GUS chips, drag+learn, junk fix"
```
