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

    @discardableResult
    func record(
        _ result: EmailActionResult,
        triggerDescription: String,
        modelID: String,
        folderContext: String,
        routingMethod: String = "",
        skillPatternMatched: String = "",
        llmRawOutput: String = ""
    ) -> UUID {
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
        record.accountID = result.accountID

        // Rich context from executor
        record.senderName = result.senderName
        record.senderAddress = result.senderAddress
        record.emailSubject = result.emailSubject
        record.emailSnippet = result.emailSnippet
        record.destinationFolder = result.destinationFolder
        record.succeeded = result.succeeded
        record.errorDetail = result.errorDetail

        // Routing context from command bar
        record.routingMethod = routingMethod
        record.skillPatternMatched = skillPatternMatched
        record.llmRawOutput = llmRawOutput
        record.actorType = result.actorType.rawValue
        record.routeType = result.routeType.rawValue
        record.confidence = result.confidence
        record.validationSummary = result.validationSummary
        record.sourceTag = result.sourceTag

        do {
            try modelContext.save()
        } catch {
            logger.error("Ledger: failed to save record — \(error.localizedDescription)")
        }
        logger.info("Ledger: \(result.actionType) · \(result.affectedEmailIDs.count) email(s) · \(result.summary)")
        return record.id
    }

    func recentEntries(limit: Int = 5) -> [EmailActionRecord] {
        var descriptor = FetchDescriptor<EmailActionRecord>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Full-text search across summary, trigger description, sender, and subject.
    func query(containing filter: String) -> [EmailActionRecord] {
        let descriptor = FetchDescriptor<EmailActionRecord>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let lowered = filter.lowercased()
        return all.filter {
            $0.summary.lowercased().contains(lowered) ||
            $0.triggerDescription.lowercased().contains(lowered) ||
            $0.actionType.lowercased().contains(lowered) ||
            $0.senderName.lowercased().contains(lowered) ||
            $0.senderAddress.lowercased().contains(lowered) ||
            $0.emailSubject.lowercased().contains(lowered)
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

    func clearAll() {
        let descriptor = FetchDescriptor<EmailActionRecord>()
        guard let all = try? modelContext.fetch(descriptor) else { return }
        for record in all {
            modelContext.delete(record)
        }
        try? modelContext.save()
        logger.info("Ledger: cleared all \(all.count) records")
    }

    private func fetchRecord(id: UUID) -> EmailActionRecord? {
        var descriptor = FetchDescriptor<EmailActionRecord>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return (try? modelContext.fetch(descriptor))?.first
    }
}
