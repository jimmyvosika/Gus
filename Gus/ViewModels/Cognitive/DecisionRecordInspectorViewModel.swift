import Foundation
import SwiftData
import SwiftUI

/// Human-readable labels for `DecisionRecord.confidenceSource` (inspector trust UX).
enum DecisionRecordInspectorFormatting: Sendable {
    /// Short title for the confidence row.
    static func confidenceSourceTitle(_ raw: String) -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case DecisionRecord.confidenceSourceSchedulerRank:
            return "Scheduler pick strength (rank)"
        case DecisionRecord.confidenceSourceModel:
            return "Model / execution estimate"
        case DecisionRecord.confidenceSourceVerifier:
            return "Verifier-adjusted"
        case DecisionRecord.confidenceSourceRefinementEvaluator:
            return "Refinement evaluator"
        case DecisionRecord.confidenceSourceHeuristic:
            return "Heuristic / default"
        case DecisionRecord.confidenceSourcePolicy:
            return "Policy engine"
        default:
            if key.isEmpty { return "Unknown" }
            return key.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    /// One-line semantics so operators do not confuse rank/heuristic with model probability.
    static func confidenceSourceExplanation(_ raw: String) -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case DecisionRecord.confidenceSourceSchedulerRank:
            return "Relative strength among scored task candidates — not LLM token probability."
        case DecisionRecord.confidenceSourceModel:
            return "Derived from execution / interpretation heuristics tied to this call (not a raw model logprob)."
        case DecisionRecord.confidenceSourceVerifier:
            return "Confidence was adjusted after verifier review of the planned action."
        case DecisionRecord.confidenceSourceRefinementEvaluator:
            return "Influenced by refinement scoring for this step."
        case DecisionRecord.confidenceSourceHeuristic:
            return "Rule- or default-based estimate when no stronger signal was recorded."
        case DecisionRecord.confidenceSourcePolicy:
            return "Set from policy risk / decision context."
        default:
            return "Internal source: \(raw). Interpret alongside reasoning and execution outcome."
        }
    }
}

/// Reusable ViewModel for inspecting DecisionRecords.
/// Decoupled from EmailCommandBar - can be used from any view.
@Observable
@MainActor
final class DecisionRecordInspectorViewModel {
    private let decisionPersistence: DecisionPersistence
    private let modelContext: ModelContext
    /// When set (e.g. last email command), that record is listed first after load.
    private let focusRecordID: UUID?
    
    var records: [DecisionRecord] = []
    var isLoading: Bool = false
    var errorMessage: String?
    
    init(decisionPersistence: DecisionPersistence, modelContext: ModelContext, focusRecordID: UUID? = nil) {
        self.decisionPersistence = decisionPersistence
        self.modelContext = modelContext
        self.focusRecordID = focusRecordID
    }

    /// Pin the matching decision record to the top when present (post-action trace UX).
    static func recordsByPinningFocus(_ records: [DecisionRecord], focus: UUID?) -> [DecisionRecord] {
        guard let fid = focus, let idx = records.firstIndex(where: { $0.id == fid }) else { return records }
        var r = records
        let item = r.remove(at: idx)
        r.insert(item, at: 0)
        return r
    }
    
    /// Load recent DecisionRecords (persisted + ephemeral)
    func loadRecent(limit: Int = 50) {
        isLoading = true
        errorMessage = nil
        
        let fetched = decisionPersistence.queryAllRecent(limit: limit)
        records = Self.recordsByPinningFocus(fetched, focus: focusRecordID)
        
        isLoading = false
    }
    
    /// Determine if a record is persisted (has persistedAt) or ephemeral
    func isPersisted(_ record: DecisionRecord) -> Bool {
        record.persistedAt != nil
    }
    
    /// Format timestamp for display
    func formatTimestamp(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
    
    /// Format confidence as percentage
    func formatConfidence(_ confidence: Double) -> String {
        "\(Int(confidence * 100))%"
    }
    
    /// Format cost in cents to dollars
    func formatCost(_ cents: Double) -> String {
        if cents < 0.01 {
            return "$0.00"
        }
        return String(format: "$%.4f", cents / 100.0)
    }

    func confidenceSourceTitle(_ raw: String) -> String {
        DecisionRecordInspectorFormatting.confidenceSourceTitle(raw)
    }

    func confidenceSourceExplanation(_ raw: String) -> String {
        DecisionRecordInspectorFormatting.confidenceSourceExplanation(raw)
    }

    /// Whether any quality/refinement fields were persisted.
    func hasQualityTrace(_ record: DecisionRecord) -> Bool {
        record.qualityGrade != nil
            || record.qualitySource != nil
            || record.refinementScore != nil
            || !(record.qualityIssues ?? []).isEmpty
    }
}
