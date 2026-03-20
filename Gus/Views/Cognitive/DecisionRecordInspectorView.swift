import SwiftUI
import SwiftData

/// Reusable view for inspecting DecisionRecords.
/// Shows required fields: timestamp, command, model, confidence, safety/verifier outcomes,
/// fallback, persistence status, execution outcome.
struct DecisionRecordInspectorView: View {
    @Bindable var viewModel: DecisionRecordInspectorViewModel
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading {
                    ProgressView("Loading decision records...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if viewModel.records.isEmpty {
                    ContentUnavailableView(
                        "No Decision Records",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("No decision records found. Records are created when using the cognitive layer.")
                    )
                } else {
                    List {
                        ForEach(viewModel.records, id: \.id) { record in
                            recordRow(record)
                        }
                    }
                }
            }
            .navigationTitle("Decision Records")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        viewModel.loadRecent()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                viewModel.loadRecent()
            }
        }
        .frame(minWidth: 600, minHeight: 400)
    }
    
    @ViewBuilder
    private func recordRow(_ record: DecisionRecord) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                // Header: Timestamp + Persistence Status
                HStack {
                    Label(viewModel.formatTimestamp(record.timestamp), systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    persistenceBadge(record)
                }
                
                // Path Type (most important - what path was taken?)
                pathTypeBadge(record)
                
                // Command
                VStack(alignment: .leading, spacing: 4) {
                    Text("Command")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(record.sourceCommand)
                        .font(.system(size: 13, weight: .medium))
                        .textSelection(.enabled)
                }

                HStack(spacing: 6) {
                    Text("Initiator:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(record.initiator.replacingOccurrences(of: "_", with: " ").capitalized)
                        .font(.caption)
                }
                
                // Model Selection (only show if not skill path)
                if record.chosenProvider != "skill" {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Model")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(record.chosenProvider) / \(record.chosenModel)")
                                .font(.system(size: 12))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Mode")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(record.modelExecutionMode.capitalized)
                                .font(.system(size: 12))
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Confidence")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                Text(viewModel.formatConfidence(record.confidence))
                                    .font(.system(size: 12, weight: .semibold))
                                confidenceIndicator(record.confidence)
                            }
                        }
                    }
                } else {
                    // Skill path - show confidence only
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Confidence")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            Text(viewModel.formatConfidence(record.confidence))
                                .font(.system(size: 12, weight: .semibold))
                            confidenceIndicator(record.confidence)
                        }
                    }
                }
                
                // Safety & Verifier Outcomes
                HStack(spacing: 16) {
                    outcomeBadge(
                        label: "Safety",
                        value: record.safetyOutcome.rawValue.capitalized,
                        color: safetyColor(record.safetyOutcome)
                    )
                    
                    if let verifier = record.verifierOutcome {
                        outcomeBadge(
                            label: "Verifier",
                            value: verifier.rawValue.capitalized,
                            color: verifierColor(verifier)
                        )
                    }
                    
                    outcomeBadge(
                        label: "Execution",
                        value: record.executionOutcome.rawValue.capitalized,
                        color: executionColor(record.executionOutcome)
                    )
                }
                
                // Fallback indicator
                if record.fallbackUsed {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10))
                        Text("Fallback used")
                            .font(.caption)
                        if let path = record.fallbackPath, !path.isEmpty {
                            Text("(\(path.joined(separator: " → ")))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.orange)
                }
                
                if record.escalationOccurred {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.forward.circle.fill")
                            .font(.system(size: 10))
                        Text("Escalated to cloud")
                            .font(.caption)
                        if let reason = record.escalationReason {
                            Text("(\(reason))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.purple)
                }
                
                // Policy decision (if present) - fix "ask" to not look like approval
                if let policyDecision = record.policyDecision {
                    let (icon, color): (String, Color) = switch policyDecision {
                    case "deny": ("xmark.shield.fill", Color.red)
                    case "ask": ("questionmark.shield.fill", Color.orange)
                    case "approve": ("checkmark.shield.fill", Color.green)
                    default: ("shield.fill", Color.secondary)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: icon)
                            .font(.system(size: 10))
                        Text("Policy: \(policyDecision.capitalized)")
                            .font(.caption)
                        if let reason = record.policyReason {
                            Text("— \(reason)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(color)
                }
                
                // Reasoning summary
                if !record.reasoningSummary.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Reasoning")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(record.reasoningSummary)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                
                HStack(spacing: 6) {
                    Text("Confidence Source:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(record.confidenceSource.capitalized)
                        .font(.caption)
                }
                
                // Affected resources
                if !record.affectedResourceIDs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Affected Resources")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(record.affectedResourceIDs.joined(separator: ", "))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                
                // Error detail (if present)
                if let error = record.errorDetail {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Error")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
                
                // Cost (if > 0)
                if record.estimatedCostCents > 0 {
                    HStack {
                        Text("Estimated Cost:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(viewModel.formatCost(record.estimatedCostCents))
                            .font(.system(size: 12, weight: .medium))
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }
    
    @ViewBuilder
    private func persistenceBadge(_ record: DecisionRecord) -> some View {
        let isPersisted = viewModel.isPersisted(record)
        HStack(spacing: 4) {
            Image(systemName: isPersisted ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 9))
            Text(isPersisted ? "Persisted" : "Ephemeral")
                .font(.caption2)
        }
        .foregroundStyle(isPersisted ? .green : .secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(isPersisted ? Color.green.opacity(0.1) : Color.secondary.opacity(0.1), in: Capsule())
    }
    
    @ViewBuilder
    private func confidenceIndicator(_ confidence: Double) -> some View {
        Circle()
            .fill(confidenceColor(confidence))
            .frame(width: 8, height: 8)
    }
    
    @ViewBuilder
    private func outcomeBadge(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
    }
    
    private func confidenceColor(_ confidence: Double) -> Color {
        if confidence >= 0.8 { return .green }
        if confidence >= 0.5 { return .orange }
        return .red
    }
    
    private func safetyColor(_ outcome: DecisionRecord.SafetyOutcome) -> Color {
        switch outcome {
        case .approved: return .green
        case .denied: return .red
        case .asked: return .orange
        case .bypassed: return .secondary
        }
    }
    
    private func verifierColor(_ outcome: DecisionRecord.VerifierOutcome) -> Color {
        switch outcome {
        case .passed: return .green
        case .failed: return .red
        case .ambiguous: return .orange
        case .skipped: return .secondary
        }
    }
    
    private func executionColor(_ outcome: DecisionRecord.ExecutionOutcome) -> Color {
        switch outcome {
        case .succeeded: return .green
        case .failed: return .red
        case .partial: return .orange
        case .cancelled: return .secondary
        }
    }
    
    @ViewBuilder
    private func pathTypeBadge(_ record: DecisionRecord) -> some View {
        let (label, icon, color): (String, String, Color) = if record.chosenProvider == "skill" {
            ("Skill Fast Path", "bolt.fill", Color.blue)
        } else if record.chosenProvider == "none" {
            ("No Model Available", "exclamationmark.triangle.fill", Color.red)
        } else {
            ("Model Path", "brain.head.profile", Color.purple)
        }
        
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
            Text(label)
                .font(.system(size: 12, weight: .semibold))
            if record.fallbackUsed {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
            }
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }
}
