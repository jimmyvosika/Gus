import Foundation
import SwiftData
import SwiftUI

/// Reusable ViewModel for inspecting DecisionRecords.
/// Decoupled from EmailCommandBar - can be used from any view.
@Observable
@MainActor
final class DecisionRecordInspectorViewModel {
    private let decisionPersistence: DecisionPersistence
    private let modelContext: ModelContext
    
    var records: [DecisionRecord] = []
    var isLoading: Bool = false
    var errorMessage: String?
    
    init(decisionPersistence: DecisionPersistence, modelContext: ModelContext) {
        self.decisionPersistence = decisionPersistence
        self.modelContext = modelContext
    }
    
    /// Load recent DecisionRecords (persisted only for now; ephemeral will be added in Milestone 4)
    func loadRecent(limit: Int = 50) {
        isLoading = true
        errorMessage = nil
        
        records = decisionPersistence.queryRecent(limit: limit)
        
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
}
