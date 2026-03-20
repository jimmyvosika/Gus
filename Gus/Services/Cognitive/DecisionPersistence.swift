import Foundation
import SwiftData
import OSLog

/// Handles hybrid persistence of DecisionRecords.
/// Persists only for high-value cases (destructive, fallback, verifier issues, etc.).
/// Maintains an in-session ephemeral buffer for low-risk records.
@MainActor
final class DecisionPersistence: @unchecked Sendable {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "DecisionPersistence")

    /// Phase E Slice 1: optional bridge from unified trace → `ModelLearningService` (bounded `qualityScores` updates only).
    weak var modelLearningService: ModelLearningService?
    
    // In-session ephemeral buffer (bounded ring buffer, max 100 records)
    private var ephemeralBuffer: [DecisionRecord] = []
    private let maxEphemeralRecords = 100
    
    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Fire-and-forget learning hook so persistence stays responsive.
    private func scheduleLearningFromDecisionRecord(_ record: DecisionRecord) {
        guard let service = modelLearningService else { return }
        Task(priority: .utility) {
            service.consumeDecisionRecord(record)
        }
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

        // 5b. Unusual routing / escalation (keep traceability)
        if record.escalationOccurred {
            return true
        }
        
        // 6. User-visible AI action executed (any successful execution with affected resources)
        // Exception: routine task-pipeline *step* generation successes are high-volume — keep ephemeral
        // unless fallback, escalation (5b), or other rules above already matched.
        if record.executionOutcome == .succeeded && !record.affectedResourceIDs.isEmpty {
            let isRoutineStepGeneration = record.initiator == "task_pipeline"
                && record.affectedResourceIDs.contains(where: { $0.hasPrefix("step:") })
                && !record.fallbackUsed
                && record.confidence >= 0.5
                && record.safetyOutcome == .bypassed
            if isRoutineStepGeneration {
                return false
            }
            return true
        }
        
        // 7. Low confidence (below threshold)
        if record.confidence < 0.5 {
            return true
        }
        
        // Default: don't persist low-risk successful operations
        return false
    }
    
    /// Persist a DecisionRecord to SwiftData or ephemeral buffer.
    /// High-value records go to SwiftData; low-risk records go to ephemeral buffer.
    func persist(_ record: DecisionRecord) async {
        if record.shouldPersist {
            // Persist to SwiftData (with persistedAt timestamp)
            var recordWithTimestamp = record
            if record.persistedAt == nil {
                recordWithTimestamp = record.with(persistedAt: Date())
            }
            let entity = DecisionRecordEntity(from: recordWithTimestamp)
            modelContext.insert(entity)
            
            do {
                try modelContext.save()
                logger.info("DecisionPersistence: Persisted record \(record.id) to SwiftData (initiator: \(record.initiator), outcome: \(record.executionOutcome.rawValue))")
                scheduleLearningFromDecisionRecord(recordWithTimestamp)
            } catch {
                logger.error("DecisionPersistence: Failed to persist record \(record.id): \(error.localizedDescription)")
            }
        } else {
            // Add to ephemeral buffer (persistedAt remains nil)
            addToEphemeralBuffer(record)
            logger.debug("DecisionPersistence: Added record \(record.id) to ephemeral buffer (low-risk operation)")
            scheduleLearningFromDecisionRecord(record)
        }
    }
    
    /// Add a record to the ephemeral buffer (bounded ring buffer).
    private func addToEphemeralBuffer(_ record: DecisionRecord) {
        ephemeralBuffer.append(record)
        
        // Maintain bounded size (remove oldest if over limit)
        if ephemeralBuffer.count > maxEphemeralRecords {
            ephemeralBuffer.removeFirst()
        }
    }
    
    /// Query persisted DecisionRecords from SwiftData.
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
    
    /// Query all DecisionRecords (persisted + ephemeral), sorted by timestamp.
    /// Ephemeral records are marked with persistedAt: nil.
    /// Deduplicates by record ID to prevent same record appearing twice.
    func queryAllRecent(limit: Int = 100) -> [DecisionRecord] {
        var allRecords: [DecisionRecord] = []
        var seenIDs = Set<UUID>()
        
        // Get persisted records
        let persisted = queryRecent(limit: limit * 2) // Get more to account for deduplication
        for record in persisted {
            if !seenIDs.contains(record.id) {
                allRecords.append(record)
                seenIDs.insert(record.id)
            }
        }
        
        // Get ephemeral records (they don't have persistedAt set)
        let ephemeral = ephemeralBuffer.sorted(by: { $0.timestamp > $1.timestamp })
        for record in ephemeral {
            if !seenIDs.contains(record.id) {
                allRecords.append(record)
                seenIDs.insert(record.id)
            }
        }
        
        // Sort all by timestamp (newest first) with deterministic tie-breaking by ID
        allRecords.sort { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp > rhs.timestamp
            }
            // Tie-break by ID (deterministic)
            return lhs.id.uuidString > rhs.id.uuidString
        }
        
        return Array(allRecords.prefix(limit))
    }
    
    /// Clear the ephemeral buffer (useful for testing or manual cleanup).
    func clearEphemeralBuffer() {
        ephemeralBuffer.removeAll()
        logger.info("DecisionPersistence: Cleared ephemeral buffer")
    }
    
    /// Get count of ephemeral records (for debugging/visibility).
    var ephemeralCount: Int {
        ephemeralBuffer.count
    }
}
