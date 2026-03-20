import Foundation
import SwiftData
import OSLog

/// Handles hybrid persistence of DecisionRecords.
/// Persists only for high-value cases (destructive, fallback, verifier issues, etc.).
@MainActor
final class DecisionPersistence: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "DecisionPersistence")
    
    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }
    
    /// Determine if a DecisionRecord should be persisted based on hybrid policy.
    func shouldPersist(_ record: DecisionRecord) -> Bool {
        // Persist if ANY of these conditions are true:
        
        // 1. Destructive action
        if record.safetyOutcome == .denied || record.safetyOutcome == .asked {
            return true
        }
        
        // 2. Fallback used
        if record.fallbackUsed {
            return true
        }
        
        // 3. Verifier disagreement/ambiguity
        if let verifier = record.verifierOutcome, verifier != .passed && verifier != .skipped {
            return true
        }
        
        // 4. Policy ask/deny
        if record.policyDecision == "ask" || record.policyDecision == "deny" {
            return true
        }
        
        // 5. Execution failure
        if record.executionOutcome == .failed {
            return true
        }
        
        // 6. User-visible AI action executed (any successful execution with affected resources)
        if record.executionOutcome == .succeeded && !record.affectedResourceIDs.isEmpty {
            return true
        }
        
        // 7. Low confidence (below threshold)
        if record.confidence < 0.5 {
            return true
        }
        
        // Default: don't persist low-risk successful operations
        return false
    }
    
    /// Persist a DecisionRecord to SwiftData.
    func persist(_ record: DecisionRecord) async {
        guard record.shouldPersist else {
            logger.debug("DecisionPersistence: Skipping persistence for record \(record.id) (shouldPersist=false)")
            return
        }
        
        let entity = DecisionRecordEntity(from: record)
        modelContext.insert(entity)
        
        do {
            try modelContext.save()
            logger.info("DecisionPersistence: Persisted record \(record.id) (initiator: \(record.initiator), outcome: \(record.executionOutcome.rawValue))")
        } catch {
            logger.error("DecisionPersistence: Failed to persist record \(record.id): \(error.localizedDescription)")
        }
    }
    
    /// Query persisted DecisionRecords.
    func queryRecent(limit: Int = 50) -> [DecisionRecord] {
        var descriptor = FetchDescriptor<DecisionRecordEntity>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        guard let entities = try? modelContext.fetch(descriptor) else {
            return []
        }
        return entities.map { $0.toRecord() }
    }
}
