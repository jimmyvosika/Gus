import SwiftUI
import SwiftData

/// Reusable view for inspecting DecisionRecords.
/// Surfaces timestamp, command, model routing (disclosure), confidence + human-readable basis,
/// structured retries, safety/verifier/execution, fallback, quality/refinement (disclosure), persistence, cost.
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

                DisclosureGroup {
                    if record.selectionReasoning.isEmpty {
                        Text("Model routing rationale was not recorded.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            Text(record.selectionReasoning)
                                .font(.system(size: 11))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 160)
                    }
                    if record.alternativesConsidered.isEmpty {
                        Text("No alternatives list was recorded.")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 4)
                    } else {
                        Text("Alternatives considered")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.top, 6)
                        ForEach(Array(record.alternativesConsidered.enumerated()), id: \.offset) { _, alt in
                            Text("• \(alt)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                } label: {
                    Label("Model routing", systemImage: "arrow.triangle.branch")
                        .font(.caption.weight(.semibold))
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
                            confidenceBasisFootnote(record)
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
                        confidenceBasisFootnote(record)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Structured retries")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(record.retryCount)")
                        .font(.system(size: 12, weight: .medium))
                    Text("Extra model attempts on the quality-gated execution path (excludes transient error retries).")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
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

                DisclosureGroup {
                    if viewModel.hasQualityTrace(record) {
                        if let grade = record.qualityGrade, !grade.isEmpty {
                            qualityRow(label: "Grade", value: grade)
                        }
                        if let src = record.qualitySource, !src.isEmpty {
                            qualityRow(label: "Source", value: src)
                        }
                        if let score = record.refinementScore {
                            qualityRow(label: "Refinement", value: String(format: "%.2f", score))
                        }
                        if let issues = record.qualityIssues, !issues.isEmpty {
                            Text("Issues")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                            ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                                Text("• \(issue)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    } else {
                        Text("Quality trace not recorded for this decision.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } label: {
                    Label("Quality & refinement", systemImage: "checkmark.seal")
                        .font(.caption.weight(.semibold))
                }

                if record.verifierOutcome != nil {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Verifier (summary)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("See badge above for outcome. Verifier reasoning is not stored on DecisionRecord.")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
    private func confidenceBasisFootnote(_ record: DecisionRecord) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(viewModel.confidenceSourceTitle(record.confidenceSource))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(viewModel.confidenceSourceExplanation(record.confidenceSource))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private func qualityRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .textSelection(.enabled)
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
