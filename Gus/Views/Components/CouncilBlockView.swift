import SwiftUI

struct CouncilBlockView: View {
    let messages: [TaskMessage]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            collapsedHeader
                .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() } }
            if isExpanded {
                expandedContent
                    .padding(.top, 8)
            }
        }
        .padding(12)
        .background(Color.purple.opacity(0.04))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.purple.opacity(0.2), lineWidth: 1)
        )
    }

    private var collapsedHeader: some View {
        HStack(spacing: 8) {
            Text("COUNCIL")
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.purple)
                .foregroundColor(.white)
                .clipShape(Capsule())
            if let decision = decisionMessage {
                Text(decision.content)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(uniquePersonalities.count) personalities")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            if let decision = decisionMessage, decision.councilRoundCount > 0 {
                Text("· \(decision.councilRoundCount) rounds")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !proposals.isEmpty {
                sectionHeader("Proposals")
                ForEach(proposals) { msg in
                    ProposalRow(message: msg, isWinner: msg.personalityID == decisionMessage?.personalityID)
                }
            }
            if !critiques.isEmpty {
                sectionHeader("Key Debate Moments")
                ForEach(critiques.prefix(4)) { msg in
                    CritiqueRow(message: msg)
                }
            }
            if !proposals.isEmpty {
                sectionHeader("Vote Results")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(proposals.count, 3)), spacing: 8) {
                    ForEach(proposals) { proposal in
                        VoteCard(
                            emoji: proposal.personalityEmoji,
                            name: proposal.personalityName,
                            score: proposal.personalityID == decisionMessage?.personalityID ? (decisionMessage?.councilScore ?? 0.0) : 0.0,
                            isWinner: proposal.personalityID == decisionMessage?.personalityID
                        )
                    }
                }
            }
        }
    }

    private var decisionMessage: TaskMessage? {
        messages.first { $0.resolvedEventType == .councilDecision }
    }
    private var proposals: [TaskMessage] {
        messages.filter { $0.resolvedEventType == .councilProposal }
    }
    private var critiques: [TaskMessage] {
        messages.filter { $0.resolvedEventType == .councilCritique }
            .sorted { $0.content.count > $1.content.count }
    }
    private var uniquePersonalities: Set<String> {
        Set(messages.compactMap { $0.personalityID.isEmpty ? nil : $0.personalityID })
    }
    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .tracking(0.5)
    }
}

private struct ProposalRow: View {
    let message: TaskMessage
    let isWinner: Bool
    @State private var showFull = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(Color.purple.opacity(0.2)).frame(width: 24, height: 24)
                Text(message.personalityEmoji.isEmpty ? "🤖" : message.personalityEmoji).font(.system(size: 11))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(message.personalityName).font(.system(size: 11, weight: .semibold))
                    if isWinner {
                        Text("WINNER")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.purple.opacity(0.2))
                            .foregroundStyle(.purple)
                            .clipShape(Capsule())
                    }
                }
                Text(message.content).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(showFull ? nil : 3)
                if !message.expandedContent.isEmpty {
                    Button(showFull ? "Hide full proposal" : "Show full proposal →") {
                        withAnimation { showFull.toggle() }
                    }
                    .font(.system(size: 10)).foregroundStyle(.purple).buttonStyle(.plain)
                    if showFull {
                        Text(message.expandedContent)
                            .font(.system(size: 12)).foregroundStyle(.primary)
                            .padding(8).background(Color.primary.opacity(0.03)).cornerRadius(6)
                    }
                }
            }
        }
        .padding(8)
        .background(isWinner ? Color.purple.opacity(0.06) : Color.clear)
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isWinner ? Color.purple.opacity(0.3) : Color.clear, lineWidth: 1))
    }
}

private struct CritiqueRow: View {
    let message: TaskMessage
    @State private var showFull = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(Color.secondary.opacity(0.1)).frame(width: 20, height: 20)
                Text(message.personalityEmoji.isEmpty ? "🤖" : message.personalityEmoji).font(.system(size: 10))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(message.personalityName).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                Text(message.content).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(showFull ? nil : 2)
                if !message.expandedContent.isEmpty {
                    Button(showFull ? "Hide" : "Show full critique →") {
                        withAnimation { showFull.toggle() }
                    }
                    .font(.system(size: 10)).foregroundStyle(.secondary).buttonStyle(.plain)
                    if showFull {
                        Text(message.expandedContent)
                            .font(.system(size: 11)).foregroundStyle(.primary)
                            .padding(6).background(Color.primary.opacity(0.02)).cornerRadius(4)
                    }
                }
            }
        }
        .padding(.leading, 12)
    }
}

private struct VoteCard: View {
    let emoji: String
    let name: String
    let score: Double
    let isWinner: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(emoji.isEmpty ? "🤖" : emoji).font(.system(size: 18))
            Text(String(format: "%.1f", score))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(isWinner ? .purple : .secondary)
            Text(name).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(isWinner ? Color.purple.opacity(0.08) : Color.primary.opacity(0.03))
        .cornerRadius(8)
    }
}
