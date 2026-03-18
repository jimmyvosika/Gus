// Gus/Services/Email/EmailActionLedger.swift
import Foundation
import SwiftData
import OSLog

@MainActor
final class EmailActionLedger {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "EmailActionLedger")
    private let undoWindowSeconds: TimeInterval = 8

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func record(_ result: EmailActionResult, triggerDescription: String, modelID: String, folderContext: String) {
        let record = EmailActionRecord()
        modelContext.insert(record)
        record.actionType = result.actionType
        record.affectedEmailIDs = result.affectedEmailIDs
        record.originalFolderID = result.originalFolderID
        record.triggerDescription = triggerDescription
        record.ruleID = result.ruleID
        record.modelID = modelID
        record.summary = result.summary
        record.canUndo = result.canUndo
        record.undoDeadline = result.canUndo ? Date().addingTimeInterval(undoWindowSeconds) : nil
        record.undoExecuted = false
        record.folderContext = folderContext
        do {
            try modelContext.save()
        } catch {
            logger.error("Ledger: failed to save record — \(error.localizedDescription)")
        }
        logger.info("Ledger: \(result.actionType) · \(result.affectedEmailIDs.count) email(s) · \(result.summary)")
    }

    func recentEntries(limit: Int = 5) -> [EmailActionRecord] {
        var descriptor = FetchDescriptor<EmailActionRecord>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Full-text search across summary, trigger description, and action type.
    func query(containing filter: String) -> [EmailActionRecord] {
        let descriptor = FetchDescriptor<EmailActionRecord>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let lowered = filter.lowercased()
        return all.filter {
            $0.summary.lowercased().contains(lowered) ||
            $0.triggerDescription.lowercased().contains(lowered) ||
            $0.actionType.lowercased().contains(lowered)
        }
    }

    func canUndo(recordID: UUID) -> Bool {
        guard let record = fetchRecord(id: recordID) else { return false }
        guard record.canUndo, !record.undoExecuted else { return false }
        if let deadline = record.undoDeadline, Date() > deadline { return false }
        return true
    }

    func markUndone(recordID: UUID) {
        guard let record = fetchRecord(id: recordID) else { return }
        record.undoExecuted = true
        do {
            try modelContext.save()
        } catch {
            logger.error("Ledger: failed to save undo — \(error.localizedDescription)")
        }
    }

    private func fetchRecord(id: UUID) -> EmailActionRecord? {
        var descriptor = FetchDescriptor<EmailActionRecord>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return (try? modelContext.fetch(descriptor))?.first
    }
}
