import SwiftUI

/// Inline line-by-line diff of two AgentRole system prompts.
struct AgentRoleDiffView: View {
    let from: AgentRole   // older version (being compared against active)
    let to: AgentRole     // active/newer version

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Diff: \(from.versionTag) → \(to.versionTag)")
                    .font(.title3.bold())
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding()

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    fieldSummarySection
                    Divider()
                    promptDiffSection
                }
                .padding()
            }
        }
        .frame(minWidth: 560, minHeight: 500)
    }

    // MARK: - Field Summary

    @ViewBuilder
    private var fieldSummarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Field Changes")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            ForEach(fieldChanges, id: \.self) { change in
                Text(change)
                    .font(.subheadline)
                    .foregroundStyle(change.hasPrefix("No field") ? .secondary : .primary)
            }
        }
    }

    private var fieldChanges: [String] {
        var changes: [String] = []
        if from.temperature != to.temperature {
            changes.append("Temperature: \(String(format: "%.1f", from.temperature)) → \(String(format: "%.1f", to.temperature))")
        }
        if from.negativeConstraintsData != to.negativeConstraintsData {
            changes.append("Negative constraints changed")
        }
        if from.pipelinePhasesData != to.pipelinePhasesData {
            changes.append("Pipeline phases changed")
        }
        if from.category != to.category {
            changes.append("Category: \(from.category) → \(to.category)")
        }
        return changes.isEmpty ? ["No field changes (metadata only)"] : changes
    }

    // MARK: - Prompt Diff

    @ViewBuilder
    private var promptDiffSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("System Prompt")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)

            if from.promptHash == to.promptHash {
                Text("No changes to system prompt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(diffLines.enumerated()), id: \.offset) { _, line in
                        diffRow(line)
                    }
                }
                .font(.caption.monospaced())
            }
        }
    }

    private func diffRow(_ line: DiffLine) -> some View {
        HStack(spacing: 0) {
            Text(line.prefix)
                .foregroundStyle(line.kind == .added ? Color.green : line.kind == .removed ? Color.red : Color.secondary)
                .frame(width: 16, alignment: .leading)
            Text(line.text)
                .foregroundStyle(line.kind == .added ? Color.green : line.kind == .removed ? Color.red : Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(line.kind == .added ? Color.green.opacity(0.08) : line.kind == .removed ? Color.red.opacity(0.08) : Color.clear)
    }

    private var diffLines: [DiffLine] {
        computeDiff(old: from.systemPrompt, new: to.systemPrompt)
    }

    // MARK: - Diff Types

    private enum DiffKind { case added, removed, same }
    private struct DiffLine {
        let text: String
        let kind: DiffKind
        var prefix: String { kind == .added ? "+" : kind == .removed ? "−" : " " }
    }

    private func computeDiff(old: String, new: String) -> [DiffLine] {
        let oldLines = old.components(separatedBy: "\n")
        let newLines = new.components(separatedBy: "\n")
        let oldSet = Set(oldLines)
        let newSet = Set(newLines)

        var result: [DiffLine] = []
        for line in oldLines where !newSet.contains(line) {
            result.append(DiffLine(text: line, kind: .removed))
        }
        for line in newLines where !oldSet.contains(line) {
            result.append(DiffLine(text: line, kind: .added))
        }
        for line in newLines where oldSet.contains(line) {
            result.append(DiffLine(text: line, kind: .same))
        }
        return result.sorted { a, b in
            let order: (DiffKind) -> Int = { k in k == .removed ? 0 : k == .added ? 1 : 2 }
            return order(a.kind) < order(b.kind)
        }
    }
}
