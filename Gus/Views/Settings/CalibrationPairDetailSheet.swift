import SwiftUI
import SwiftData

/// Full conversation view for a single calibration pair:
/// Test Prompt → Model Response → Judge Scoring
struct CalibrationPairDetailSheet: View {
    let runID: UUID
    let modelID: String
    let roleSlug: String
    let pairScore: Double
    /// When set, shows only the single response from the clicked audit log entry.
    /// When nil (old events pre-dating this field), shows all responses for the pair.
    var responseID: UUID? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query private var allResponses: [CalibrationResponse]
    @Query private var allEvaluations: [CalibrationEvaluation]
    @Query(sort: \CalibrationTestPrompt.createdAt) private var allPrompts: [CalibrationTestPrompt]

    // Filter in-memory since SwiftData #Predicate with multiple UUID conditions is finicky.
    // If a specific responseID was provided (from the audit event), pin to that response;
    // otherwise show all responses for this (run × model × role) — backwards-compatible for
    // older events that pre-date the responseID field.
    private var matchingResponses: [CalibrationResponse] {
        let byPair = allResponses.filter { $0.runID == runID && $0.modelID == modelID && $0.roleSlug == roleSlug }
        if let rid = responseID {
            return byPair.filter { $0.id == rid }
        }
        return byPair
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Header
                    headerSection

                    if matchingResponses.isEmpty {
                        ContentUnavailableView(
                            "No response data",
                            systemImage: "doc.questionmark",
                            description: Text("Response text was not stored for this pair.")
                        )
                    } else {
                        ForEach(matchingResponses, id: \.id) { response in
                            pairCard(for: response)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("\(modelID) as \(roleSlug)")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 620, minHeight: 500)
    }

    // MARK: - Header

    private var headerSection: some View {
        GroupBox {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(modelID, systemImage: "cpu").font(.headline)
                    Label(roleSlug, systemImage: "person.fill").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(pairScore))")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(scoreColor(pairScore))
                    Text("composite score").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Pair Card (one card per response+evaluation)

    private func pairCard(for response: CalibrationResponse) -> some View {
        let prompt = allPrompts.first { $0.id == response.testPromptID }
        let evaluation = allEvaluations.first { $0.responseID == response.id }

        return VStack(alignment: .leading, spacing: 12) {
            // Test prompt
            if let p = prompt {
                conversationBubble(
                    label: "Test Prompt",
                    icon: "questionmark.bubble.fill",
                    iconColor: .blue,
                    content: p.promptText,
                    metadata: "domain: \(p.domain)"
                )
            }

            // Model response
            conversationBubble(
                label: "Model Response · \(modelID)",
                icon: "cpu.fill",
                iconColor: .purple,
                content: response.responseText,
                metadata: "\(response.responseTokens) tokens · \(response.responseTimeMs)ms · temp \(String(format: "%.1f", response.temperature))"
            )

            // Judge scoring
            if let eval = evaluation {
                judgeSection(eval)
            } else {
                GroupBox {
                    Label("No judge evaluation recorded for this response.", systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Conversation Bubble

    private func conversationBubble(label: String, icon: String, iconColor: Color, content: String, metadata: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label(label, systemImage: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(iconColor)
                Text(content)
                    .font(.caption)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(metadata)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Judge Section

    private func judgeSection(_ eval: CalibrationEvaluation) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Label("Judge · \(eval.judgeModelID)", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)

                // Score bars
                VStack(alignment: .leading, spacing: 6) {
                    scoreBar("Persona Adherence",  value: eval.adherence,       weight: "35%", color: .indigo)
                    scoreBar("Priority Alignment", value: eval.priorityAlignment, weight: "25%", color: .blue)
                    scoreBar("Factual Accuracy",   value: eval.factualAccuracy,  weight: "20%", color: .teal)
                    scoreBar("Tone",               value: eval.tone,             weight: "10%", color: .orange)
                    scoreBar("Format Compliance",  value: eval.formatCompliance, weight: "10%", color: .pink)
                }

                Divider()

                // Reasoning
                if !eval.reasoning.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Judge Reasoning").font(.caption.weight(.semibold))
                        Text(eval.reasoning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }

                // Constraint violations
                let violations = eval.constraintViolations.filter { $0.violated }
                if !violations.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Constraint Violations").font(.caption.weight(.semibold)).foregroundStyle(.red)
                        ForEach(violations, id: \.constraint) { v in
                            Label(v.constraint, systemImage: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }
                    }
                }

                // Raw output disclosure
                DisclosureGroup("Raw judge output") {
                    Text(eval.judgeRawOutput)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
    }

    private func scoreBar(_ label: String, value: Double, weight: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption2)
                .frame(width: 140, alignment: .leading)
            ProgressView(value: max(0, value - 1), total: 4)  // 1–5 scale
                .tint(color)
                .frame(maxWidth: .infinity)
            Text(String(format: "%.0f", value))
                .font(.caption2.monospacedDigit().weight(.medium))
                .frame(width: 16)
            Text(weight)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(width: 28)
        }
    }

    private func scoreColor(_ score: Double) -> Color {
        score >= 70 ? .green : score >= 40 ? .orange : .red
    }
}
