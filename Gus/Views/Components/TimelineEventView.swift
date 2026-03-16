import SwiftUI

struct TimelineEventView: View {
    let message: TaskMessage
    let allMessages: [TaskMessage]
    var onAnswer: ((TaskMessage, String) -> Void)?
    var onArtifactPreview: ((String) -> Void)?

    var body: some View {
        switch message.resolvedEventType {
        case .phaseTransition:
            PhaseTransitionView(content: message.content)
        case .userMessage:
            userMessageView
        case .userReply:
            userReplyView
        case .question:
            questionView
        case .stepStart:
            stepStartView
        case .stepComplete:
            stepCompleteView
        case .stepFailed:
            errorView
        case .councilDecision:
            councilDecisionView
        case .councilStart, .councilProposal, .councilCritique, .councilVote:
            if message.councilSessionID != nil {
                EmptyView()
            } else {
                statusView
            }
        case .artifact:
            artifactView
        case .verification:
            verificationView
        case .status:
            statusView
        case .error:
            errorView
        case .text, .summary:
            textView
        case .plan:
            planView
        }
    }

    // MARK: - User Messages

    private var userMessageView: some View {
        HStack {
            Spacer(minLength: 60)
            Text(message.content)
                .font(.system(size: 13))
                .padding(10)
                .background(Color.blue.opacity(0.12))
                .foregroundStyle(.primary)
                .cornerRadius(12)
        }
        .padding(.vertical, 2)
    }

    private var userReplyView: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if let parentID = message.parentMessageID,
               let parent = allMessages.first(where: { $0.id == parentID }) {
                ReplyPreviewView(
                    parentContent: parent.content,
                    parentPersonalityEmoji: parent.personalityEmoji,
                    parentPersonalityName: parent.personalityName
                )
            }
            userMessageView
        }
    }

    // MARK: - Questions

    @State private var replyText = ""

    private var questionView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.personalityName.isEmpty {
                PersonalityBadgeView(
                    emoji: message.personalityEmoji, name: message.personalityName,
                    category: message.personalityCategory, modelName: message.modelRaw,
                    providerRaw: message.providerRaw, timestamp: message.createdAt
                )
            }
            Text(message.content)
                .font(.system(size: 13))
            if message.awaitingReply {
                HStack(spacing: 8) {
                    TextField("Type your answer...", text: $replyText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { submitAnswer() }
                    Button("Send") { submitAnswer() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(replyText.isEmpty)
                }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.06))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1.5)
        )
    }

    private func submitAnswer() {
        guard !replyText.isEmpty else { return }
        onAnswer?(message, replyText)
        replyText = ""
    }

    // MARK: - Step Events

    private var stepStartView: some View {
        VStack(alignment: .leading, spacing: 4) {
            PersonalityBadgeView(
                emoji: message.personalityEmoji, name: message.personalityName,
                category: message.personalityCategory, modelName: message.modelRaw,
                providerRaw: message.providerRaw, timestamp: message.createdAt
            )
            Text(message.content)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(8)
    }

    private var stepCompleteView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.personalityName.isEmpty {
                PersonalityBadgeView(
                    emoji: message.personalityEmoji, name: message.personalityName,
                    category: message.personalityCategory, modelName: message.modelRaw,
                    providerRaw: message.providerRaw, timestamp: message.createdAt
                )
            }
            Text(message.content)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            if !message.artifactPaths.isEmpty {
                ForEach(message.artifactPaths, id: \.self) { path in
                    ArtifactCardView(
                        filePath: path,
                        artifactType: message.artifactType,
                        fileSize: message.artifactFileSize,
                        personalityName: message.personalityName,
                        stepNumber: message.stepNumber,
                        onPreview: onArtifactPreview
                    )
                }
            }
        }
        .padding(12)
        .overlay(
            Rectangle()
                .fill(Color.green.opacity(0.4))
                .frame(width: 3),
            alignment: .leading
        )
        .background(Color.primary.opacity(0.02))
        .cornerRadius(8)
    }

    // MARK: - Council Decision

    @ViewBuilder
    private var councilDecisionView: some View {
        let sessionMessages = allMessages.filter { $0.councilSessionID == message.councilSessionID }
        if sessionMessages.count > 1 {
            CouncilBlockView(messages: sessionMessages)
        } else {
            HStack(spacing: 8) {
                Text("COUNCIL")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.purple)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                Text(message.content)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
            }
            .padding(10)
            .background(Color.purple.opacity(0.06))
            .cornerRadius(8)
        }
    }

    // MARK: - Artifacts

    private var artifactView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(message.artifactPaths, id: \.self) { path in
                ArtifactCardView(
                    filePath: path,
                    artifactType: message.artifactType.isEmpty ? inferType(from: path) : message.artifactType,
                    fileSize: message.artifactFileSize > 0 ? message.artifactFileSize : fileSize(at: path),
                    personalityName: message.personalityName,
                    stepNumber: message.stepNumber,
                    onPreview: onArtifactPreview
                )
                let ext = (path as NSString).pathExtension.lowercased()
                if ["jpg", "jpeg", "png", "gif", "webp", "svg"].contains(ext) {
                    InlineImagePreview(filePath: path) { onArtifactPreview?(path) }
                }
            }
        }
    }

    // MARK: - Standard Views

    private var statusView: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(message.content)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var errorView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !message.personalityName.isEmpty {
                PersonalityBadgeView(
                    emoji: message.personalityEmoji, name: message.personalityName,
                    category: message.personalityCategory, modelName: message.modelRaw,
                    providerRaw: message.providerRaw, timestamp: message.createdAt
                )
            }
            Text(message.content)
                .font(.system(size: 13))
        }
        .padding(12)
        .background(Color.red.opacity(0.06))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.red.opacity(0.3), lineWidth: 1.5)
        )
    }

    private var textView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !message.personalityName.isEmpty {
                PersonalityBadgeView(
                    emoji: message.personalityEmoji, name: message.personalityName,
                    category: message.personalityCategory, modelName: message.modelRaw,
                    providerRaw: message.providerRaw, timestamp: message.createdAt
                )
            } else if message.sender != .human {
                LegacyProviderHeader(message: message)
            }
            Text(message.content)
                .font(.system(size: 13))
                .textSelection(.enabled)
        }
        .padding(10)
        .background(message.sender == .human ? Color.blue.opacity(0.08) : Color.primary.opacity(0.04))
        .cornerRadius(10)
    }

    private var planView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Task Plan")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.purple)
                Spacer()
            }
            Text(message.content)
                .font(.system(size: 12))
                .textSelection(.enabled)
        }
        .padding(12)
        .background(Color.purple.opacity(0.04))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.purple.opacity(0.2), lineWidth: 1)
        )
    }

    private var verificationView: some View {
        let borderColor: Color = message.content.contains("✅") ? .green :
                                  message.content.contains("❌") ? .red : .orange
        return VStack(alignment: .leading) {
            Text(message.content)
                .font(.system(size: 12))
        }
        .padding(10)
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor.opacity(0.4), lineWidth: 1)
        )
    }

    // MARK: - Helpers

    private func inferType(from path: String) -> String {
        (path as NSString).pathExtension.lowercased()
    }

    private func fileSize(at path: String) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
    }
}

// MARK: - Legacy Provider Header

private struct LegacyProviderHeader: View {
    let message: TaskMessage
    var body: some View {
        HStack(spacing: 6) {
            if let provider = message.provider {
                Text(provider.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            if !message.modelRaw.isEmpty {
                Text(message.modelRaw)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            if message.stepNumber > 0 {
                Text("Step \(message.stepNumber)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Text(message.createdAt, style: .time)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
    }
}
