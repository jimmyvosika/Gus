import Foundation
import SwiftData
import os

actor OutcomeTracker {
    // @MainActor init pattern — same as RoleCalibrationEngine, SkillPackageService
    nonisolated(unsafe) let modelContext: ModelContext
    nonisolated(unsafe) let auditLedger: AuditLedgerService?
    nonisolated let logger = Logger(subsystem: "com.gus", category: "OutcomeTracker")

    /// Phase E Slice 4: Optional bridge from user outcome feedback → `ModelLearningService` (bounded `qualityScores` updates only).
    nonisolated(unsafe) weak var modelLearningService: ModelLearningService?

    @MainActor
    init(modelContext: ModelContext, auditLedger: AuditLedgerService? = nil) {
        self.modelContext = modelContext
        self.auditLedger = auditLedger
    }

    // MARK: - Record an outcome

    /// Records an explicit or inferred quality signal for a completed task.
    /// - Parameters:
    ///   - taskID: UUID of the ProjectTask
    ///   - modelID: Ollama/Claude model ID that ran the task (from task.lastPipelineModelID)
    ///   - roleSlug: AgentRole slug that processed the task
    ///   - signal: The quality signal (explicit or inferred)
    ///   - weight: 1.0 for explicit user action, 0.8 for passive 24h inference
    ///   - projectScope: optional project identifier for scoped matrices
    ///   - pipelinePhase: AgentPipeline.Phase rawValue; empty string if unknown
    func recordOutcome(
        taskID: UUID,
        modelID: String,
        roleSlug: String,
        signal: OutcomeSignal,
        weight: Double = 1.0,
        projectScope: String? = nil,
        pipelinePhase: String = ""
    ) async {
        let record = OutcomeRecord()
        record.taskID = taskID
        record.modelID = modelID
        record.roleSlug = roleSlug
        record.signal = signal
        record.weight = weight
        record.projectScope = projectScope
        record.pipelinePhase = pipelinePhase
        record.recordedAt = Date()
        modelContext.insert(record)
        do { try modelContext.save() } catch { logger.error("recordOutcome save failed: \(error)") }

        // Phase E Slice 4: Fire-and-forget learning hook so outcome recording stays responsive.
        if let service = modelLearningService {
            Task(priority: .utility) {
                service.consumeOutcomeFeedback(
                    taskID: taskID,
                    modelID: modelID,
                    signal: signal,
                    weight: weight,
                    pipelinePhase: pipelinePhase
                )
            }
        }

        auditLedger?.record(
            .outcomeRecorded(
                taskID: taskID,
                modelID: modelID,
                roleSlug: roleSlug,
                signal: signal.rawValue,
                weight: weight
            ),
            taskID: taskID,
            personalityID: nil,
            modelID: modelID
        )
    }

    // MARK: - Aggregate outcomes into CalibrationMatrix

    /// Rolls up all un-aggregated OutcomeRecords into CalibrationMatrix.feedbackScore.
    /// Called daily by GusApp's dmsTimer (or on-demand in tests).
    /// Uses a weighted rolling average: new = old * (n/(n+w)) + quality * (w/(n+w))
    /// where n = current feedbackCount, w = outcome weight, quality = signal.qualityScore
    func aggregateOutcomes() async {
        let descriptor = FetchDescriptor<OutcomeRecord>(
            predicate: #Predicate { $0.isAggregated == false }
        )
        guard let records = try? modelContext.fetch(descriptor), !records.isEmpty else { return }

        // Group by (modelID, roleSlug, projectScope)
        var groups: [GroupKey: [OutcomeRecord]] = [:]
        for record in records {
            let key = GroupKey(modelID: record.modelID, roleSlug: record.roleSlug, projectScope: record.projectScope)
            groups[key, default: []].append(record)
        }

        var matricesUpdated = 0

        for (key, groupRecords) in groups {
            guard !key.modelID.isEmpty, !key.roleSlug.isEmpty else {
                // Mark as aggregated anyway so we don't reprocess
                for r in groupRecords { r.isAggregated = true }
                continue
            }

            // Find or create CalibrationMatrix
            let matrix = findOrCreateMatrix(modelID: key.modelID, roleSlug: key.roleSlug, projectScope: key.projectScope)

            // Rolling weighted average
            for record in groupRecords {
                let quality = record.signal.qualityScore
                let w = record.weight
                let n = Double(matrix.feedbackCount)
                if n == 0 {
                    matrix.feedbackScore = quality
                } else {
                    matrix.feedbackScore = (matrix.feedbackScore ?? quality) * (n / (n + w)) + quality * (w / (n + w))
                }
                matrix.feedbackCount += 1  // count by records, not by weight
                record.isAggregated = true
            }
            matrix.recomputeBlendedScore()
            matricesUpdated += 1
        }

        do { try modelContext.save() } catch { logger.error("aggregateOutcomes save failed: \(error)") }
        logger.info("aggregateOutcomes: processed \(records.count) records, updated \(matricesUpdated) matrices")

        auditLedger?.record(
            .feedbackAggregated(
                recordsProcessed: records.count,
                matricesUpdated: matricesUpdated
            ),
            taskID: nil,
            personalityID: nil,
            modelID: nil
        )
    }

    // MARK: - Private helpers

    private struct GroupKey: Hashable {
        let modelID: String
        let roleSlug: String
        let projectScope: String?
    }

    private func findOrCreateMatrix(modelID: String, roleSlug: String, projectScope: String?) -> CalibrationMatrix {
        let fetchDescriptor = FetchDescriptor<CalibrationMatrix>(
            predicate: #Predicate {
                $0.modelID == modelID && $0.roleSlug == roleSlug
            }
        )
        let existing = (try? modelContext.fetch(fetchDescriptor)) ?? []
        let scoped = existing.first { $0.projectScope == projectScope }
        if let m = scoped { return m }
        let m = CalibrationMatrix()
        m.modelID = modelID
        m.roleSlug = roleSlug
        m.projectScope = projectScope
        m.lastCalibrated = Date()
        modelContext.insert(m)
        return m
    }
}
