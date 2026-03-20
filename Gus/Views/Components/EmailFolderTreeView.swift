import SwiftUI
import SwiftData

struct EmailFolderTreeView: View {
    let folders: [EmailFolder]
    let accountID: UUID
    @Binding var selectedFolderID: String?
    let onDrop: (String, EmailFolder) -> Void   // (providerMessageID, destinationFolder)

    /// Expansion state lifted out of FolderNodeView so it persists across re-renders
    @State private var expandedFolderIDs: Set<String> = []

    var body: some View {
        ForEach(Self.rootFolders(in: accountFolders), id: \.folderID) { folder in
            FolderNodeView(
                folder: folder,
                allFolders: accountFolders,
                selectedFolderID: $selectedFolderID,
                expandedFolderIDs: $expandedFolderIDs,
                depth: 0,
                onDrop: onDrop
            )
        }
    }

    private var accountFolders: [EmailFolder] {
        folders.filter { $0.accountID == accountID }
    }

    /// Root folders are those whose parentFolderID is not the folderID of any known folder.
    /// Exchange always stores a parentFolderId (the hidden MsgFolderRoot), so we cannot
    /// rely on parentFolderID == "". Instead we treat any folder whose parent is absent
    /// from the fetched list as a top-level node.
    static func rootFolders(in folders: [EmailFolder]) -> [EmailFolder] {
        let knownIDs = Set(folders.map(\.folderID))
        return folders
            .filter { !knownIDs.contains($0.parentFolderID) }
            .sorted { $0.displayName < $1.displayName }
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
    @Binding var expandedFolderIDs: Set<String>
    let depth: Int
    let onDrop: (String, EmailFolder) -> Void

    @State private var isDropTargeted = false

    private var isExpanded: Bool {
        expandedFolderIDs.contains(folder.folderID)
    }

    private var children: [EmailFolder] {
        EmailFolderTreeView.children(of: folder.folderID, in: allFolders)
    }

    var body: some View {
        let isSelected = selectedFolderID == folder.folderID

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if !children.isEmpty {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeInOut(duration: 0.15), value: isExpanded)
                        .onTapGesture {
                            if expandedFolderIDs.contains(folder.folderID) {
                                expandedFolderIDs.remove(folder.folderID)
                            } else {
                                expandedFolderIDs.insert(folder.folderID)
                            }
                        }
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
            .simultaneousGesture(TapGesture().onEnded {
                selectedFolderID = folder.folderID
                // Expand/collapse is handled exclusively by the chevron tap gesture above
            })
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
                        expandedFolderIDs: $expandedFolderIDs,
                        depth: depth + 1,
                        onDrop: onDrop
                    )
                }
            }
        }
    }

    private var folderIcon: String {
        switch folder.wellKnownName.lowercased() {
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
