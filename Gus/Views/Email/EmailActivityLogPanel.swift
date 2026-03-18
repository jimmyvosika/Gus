// Gus/Views/Email/EmailActivityLogPanel.swift
import SwiftUI
import SwiftData

struct EmailActivityLogPanel: View {
    @Binding var isOpen: Bool
    @Query(sort: \EmailActionRecord.timestamp, order: .reverse) private var allRecords: [EmailActionRecord]

    @State private var activeFilter: LogFilter = .all
    var highlightedRecordIDs: [UUID] = []

    enum LogFilter: String, CaseIterable {
        case all = "All"
        case moves = "Moves"
        case rules = "Rules"
        case deleted = "Deleted"
        case unsubscribed = "Unsubscribed"
    }

    var filteredRecords: [EmailActionRecord] {
        switch activeFilter {
        case .all: return allRecords
        case .moves: return allRecords.filter { $0.actionType == "bulkMove" || $0.actionType == "archive" }
        case .rules: return allRecords.filter { $0.actionType == "createRule" }
        case .deleted: return allRecords.filter { $0.actionType == "delete" || $0.actionType == "permanentDelete" }
        case .unsubscribed: return allRecords.filter { $0.actionType == "unsubscribe" }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Activity Log")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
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

            if filteredRecords.isEmpty {
                ContentUnavailableView("No activity yet", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                    .frame(maxHeight: .infinity)
            } else {
                List(filteredRecords, id: \.id) { record in
                    logRow(record)
                        .listRowBackground(highlightedRecordIDs.contains(record.id) ? Color.accentColor.opacity(0.1) : nil)
                }
                .listStyle(.plain)
            }
        }
        .frame(width: 300)
        .background(.regularMaterial)
        .overlay(alignment: .leading) {
            Divider()
        }
    }

    @ViewBuilder
    private func logRow(_ record: EmailActionRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                actionBadge(record.actionType)
                Spacer()
                Text(record.timestamp, style: .date)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            Text(record.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
            if !record.triggerDescription.isEmpty {
                Text("\"\(record.triggerDescription)\"")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .italic()
            }
            if !record.modelID.isEmpty {
                Text(record.modelID)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func actionBadge(_ actionType: String) -> some View {
        let (label, color): (String, Color) = {
            switch actionType {
            case "bulkMove", "archive": return ("moved", .blue)
            case "delete", "permanentDelete": return ("deleted", .red)
            case "createRule": return ("rule", .green)
            case "unsubscribe": return ("unsubscribed", .orange)
            case "createTask": return ("task", .purple)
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
}
