// Gus/Views/Email/EmailActivityLogPanel.swift
import SwiftUI
import SwiftData
import AppKit

struct EmailActivityLogPanel: View {
    @Binding var isOpen: Bool
    @Query(sort: \EmailActionRecord.timestamp, order: .reverse) private var allRecords: [EmailActionRecord]

    @State private var activeFilter: LogFilter = .all
    @State private var showClearConfirm = false
    /// Scroll target for the activity list (latest command run rows).
    @State private var scrollTargetID: UUID? = nil
    var highlightedRecordIDs: [UUID] = []
    var onClear: (() -> Void)? = nil

    enum LogFilter: String, CaseIterable {
        case all = "All"
        case moves = "Moves"
        case rules = "Rules"
        case deleted = "Deleted"
        case unsubscribed = "Unsub"
        case failed = "Failed"
    }

    var filteredRecords: [EmailActionRecord] {
        switch activeFilter {
        case .all: return allRecords
        case .moves: return allRecords.filter { $0.actionType == "bulkMove" || $0.actionType == "archive" }
        case .rules: return allRecords.filter { $0.actionType == "createRule" || $0.actionType == "keepEmail" }
        case .deleted: return allRecords.filter { $0.actionType == "delete" || $0.actionType == "permanentDelete" }
        case .unsubscribed: return allRecords.filter { $0.actionType == "unsubscribe" }
        case .failed: return allRecords.filter { !$0.succeeded }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Activity Log")
                    .font(.system(size: 13, weight: .semibold))
                Text("(\(allRecords.count))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                // Copy all to clipboard
                Button {
                    copyAllToClipboard()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help("Copy entire log to clipboard")
                // Clear all
                Button {
                    showClearConfirm = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.red.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Clear activity log")
                // Close
                Button(action: { withAnimation { isOpen = false } }) {
                    Image(systemName: "xmark").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            // Filter chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(LogFilter.allCases, id: \.self) { filter in
                        Button(filter.rawValue) { activeFilter = filter }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .tint(activeFilter == filter ? Color.accentColor : Color.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }

            Divider()

            if !highlightedRecordIDs.isEmpty {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor.opacity(0.85))
                    Text("Latest command: highlighted rows below.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.07))
                Divider()
            }

            if filteredRecords.isEmpty {
                ContentUnavailableView("No activity yet", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                    .frame(maxHeight: .infinity)
            } else {
                List(filteredRecords, id: \.id) { record in
                    logRow(record)
                        .listRowBackground(logRowBackground(for: record))
                }
                .listStyle(.plain)
                .scrollPosition(id: $scrollTargetID, anchor: .top)
            }
        }
        .frame(width: 340)
        .onChange(of: isOpen) { _, open in
            if open { syncScrollTargetToHighlights() }
        }
        .onChange(of: highlightedRecordIDs) { _, _ in
            syncScrollTargetToHighlights()
        }
        .onChange(of: activeFilter) { _, _ in
            syncScrollTargetToHighlights()
        }
        .background(.regularMaterial)
        .overlay(alignment: .leading) {
            Divider()
        }
        .alert("Clear Activity Log?", isPresented: $showClearConfirm) {
            Button("Clear All", role: .destructive) {
                onClear?()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will remove all \(allRecords.count) records. This cannot be undone.")
        }
    }

    // MARK: - Latest run scroll + row chrome

    private func highlightedSet() -> Set<UUID> {
        Set(highlightedRecordIDs)
    }

    private func syncScrollTargetToHighlights() {
        guard isOpen else { return }
        let wanted = highlightedSet()
        guard !wanted.isEmpty else {
            scrollTargetID = nil
            return
        }
        if let first = filteredRecords.first(where: { wanted.contains($0.id) }) {
            scrollTargetID = first.id
        } else {
            scrollTargetID = nil
        }
    }

    private func logRowBackground(for record: EmailActionRecord) -> Color? {
        guard highlightedSet().contains(record.id) else { return nil }
        if record.undoExecuted {
            return Color.secondary.opacity(0.08)
        }
        return Color.accentColor.opacity(0.13)
    }

    // MARK: - Log Row

    @ViewBuilder
    private func logRow(_ record: EmailActionRecord) -> some View {
        let isRunHighlight = highlightedSet().contains(record.id)
        let barColor: Color = {
            guard isRunHighlight else { return .clear }
            return record.undoExecuted ? Color.secondary.opacity(0.55) : Color.accentColor
        }()
        HStack(alignment: .top, spacing: 0) {
            Rectangle()
                .fill(barColor)
                .frame(width: isRunHighlight ? 3 : 0)
            logRowInner(record)
                .padding(.leading, isRunHighlight ? 8 : 0)
        }
    }

    @ViewBuilder
    private func logRowInner(_ record: EmailActionRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            // Row 1: Badge + timestamp
            HStack {
                actionBadge(record.actionType, succeeded: record.succeeded)
                if record.undoExecuted {
                    Text("UNDONE")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.orange.opacity(0.12), in: Capsule())
                }
                Spacer()
                Text(record.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            // Row 2: Sender + Subject
            if !record.senderName.isEmpty || !record.senderAddress.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "person.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(record.senderName.isEmpty ? record.senderAddress : record.senderName)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
            }

            if !record.emailSubject.isEmpty {
                Text(record.emailSubject)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            }

            // Row 3: Result summary
            if !record.summary.isEmpty {
                Text(record.summary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            // Row 4: Command that triggered this
            if !record.triggerDescription.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                    Text("\"\(record.triggerDescription)\"")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .italic()
                        .lineLimit(1)
                }
            }

            // Row 5: Routing + destination
            HStack(spacing: 8) {
                let attribution = EmailAttributionMapper.attribution(
                    actorType: record.actorType,
                    routeType: record.routeType,
                    sourceTag: record.sourceTag,
                    routingMethod: record.routingMethod
                )
                ActionAttributionChips(
                    sourceLabel: attribution.sourceLabel,
                    sourceIcon: attribution.sourceIcon,
                    routeLabel: attribution.routeLabel
                )
                if let accountID = record.accountID {
                    Label(String(accountID.uuidString.prefix(6)), systemImage: "at")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                if !record.destinationFolder.isEmpty {
                    Label(record.destinationFolder, systemImage: "folder")
                        .font(.system(size: 9))
                        .foregroundStyle(.purple.opacity(0.8))
                }
            }

            if !record.sourceTag.isEmpty {
                Text("Source tag: \(record.sourceTag)")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            // Row 6: Error detail
            if !record.succeeded && !record.errorDetail.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.red)
                    Text(record.errorDetail)
                        .font(.system(size: 10))
                        .foregroundStyle(.red.opacity(0.8))
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Badges & Icons

    @ViewBuilder
    private func actionBadge(_ actionType: String, succeeded: Bool) -> some View {
        let (label, color): (String, Color) = {
            if !succeeded { return ("failed", .red) }
            switch actionType {
            case "bulkMove", "archive": return ("moved", .blue)
            case "delete", "permanentDelete": return ("deleted", .red)
            case "createRule", "keepEmail": return ("rule", .green)
            case "unsubscribe": return ("unsubscribed", .orange)
            case "createTask": return ("task", .purple)
            case "markRead": return ("read", .gray)
            default: return (actionType, Color.gray)
            }
        }()
        Text(label)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    // MARK: - Copy

    private func copyAllToClipboard() {
        let header = "=== GUS Email Activity Log ===\nExported: \(Date().formatted())\nRecords: \(filteredRecords.count)\n"
        let separator = "\n" + String(repeating: "─", count: 50) + "\n"
        let body = filteredRecords.map(\.exportString).joined(separator: separator)
        let full = header + separator + body + separator + "=== End of Log ==="

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(full, forType: .string)
    }
}

struct ActionAttributionChips: View {
    let sourceLabel: String
    let sourceIcon: String
    let routeLabel: String

    var body: some View {
        HStack(spacing: 6) {
            Label(sourceLabel, systemImage: sourceIcon)
                .font(.system(size: 9))
                .foregroundStyle(.mint.opacity(0.95))
            Text(routeLabel)
                .font(.system(size: 9))
                .foregroundStyle(.blue.opacity(0.9))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.blue.opacity(0.1), in: Capsule())
        }
    }
}
