import SwiftUI

struct CouncilDecisionCard: View {
    let decisions: [CouncilDecision]
    var onAccept: ((CouncilDecision) -> Void)?
    var onOverride: ((CouncilDecision) -> Void)?
    var onViewDebate: ((CouncilDecision) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Council Decisions (\(decisions.count) to review)", systemImage: "clipboard")
                .font(.headline)
            ForEach(decisions) { decision in
                decisionRow(decision)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 1)
    }

    private func decisionRow(_ decision: CouncilDecision) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(decision.question)
                .font(.subheadline)
                .fontWeight(.medium)
                .lineLimit(1)
            HStack {
                Text("Winner: \(decision.winningProposal)")
                    .font(.caption)
                Text("(\(String(format: "%.1f", decision.finalScore))/10, \(Int(decision.agreementScore * 100))% agree)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let runner = decision.runnerUp {
                Text("Runner-up: \(runner)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("Accept") { onAccept?(decision) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                Button("Override") { onOverride?(decision) }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("View Debate") { onViewDebate?(decision) }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
