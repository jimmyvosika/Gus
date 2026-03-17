import SwiftUI

/// UI card for a single intake question — supports multiple-choice, free-text, and confirmation.
///
/// Auto-filled questions are shown with a source badge and can be overridden.
struct IntakeQuestionCard: View {
    @Bindable var question: IntakeQuestion
    let onAnswerOption: (Int) -> Void
    let onAnswerText: (String) -> Void

    @State private var localText: String = ""
    @State private var isOverridingAutoFill: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Question header
            HStack(alignment: .top) {
                Text(question.question)
                    .font(.headline)

                Spacer()

                if question.isAutoFilled && !isOverridingAutoFill {
                    autoFilledBadge
                }
            }

            // Reason tooltip
            if !question.reason.isEmpty {
                Text(question.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .italic()
            }

            // Answer area
            if question.isAutoFilled && !isOverridingAutoFill {
                autoFilledAnswer
            } else {
                switch question.questionType {
                case .multipleChoice:
                    multipleChoiceOptions
                case .freeText:
                    freeTextInput
                case .confirmation:
                    confirmationToggle
                }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(question.isAnswered ? Color.green.opacity(0.04) : Color(.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(question.isAnswered ? Color.green.opacity(0.3) : Color.secondary.opacity(0.15), lineWidth: 1)
        )
        .onAppear {
            localText = question.answerText
        }
    }

    // MARK: - Auto-Filled

    private var autoFilledBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "sparkle")
                .font(.caption2)
            Text("From \(question.autoFilledFrom)")
                .font(.caption2)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.blue.opacity(0.1), in: Capsule())
        .foregroundStyle(.blue)
    }

    private var autoFilledAnswer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                Text(question.resolvedAnswer)
                    .foregroundStyle(.secondary)
            }

            Button("Override") {
                isOverridingAutoFill = true
                question.isAnswered = false
                question.autoFilledFrom = ""
            }
            .font(.caption)
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
        }
    }

    // MARK: - Multiple Choice

    @State private var showCustomInput: Bool = false

    private var multipleChoiceOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                Button {
                    showCustomInput = false
                    onAnswerOption(index)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: question.selectedOptionIndex == index && !showCustomInput ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(question.selectedOptionIndex == index && !showCustomInput ? Color.accentColor : Color.secondary)
                            .font(.body)

                        Text(option)
                            .foregroundStyle(.primary)

                        Spacer()
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(question.selectedOptionIndex == index && !showCustomInput ? Color.accentColor.opacity(0.08) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }

            // "Other" option — lets user type a custom answer
            Button {
                showCustomInput = true
                question.selectedOptionIndex = -1
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: showCustomInput ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(showCustomInput ? Color.accentColor : Color.secondary)
                        .font(.body)

                    Text("Other...")
                        .foregroundStyle(.secondary)

                    Spacer()
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(showCustomInput ? Color.accentColor.opacity(0.08) : Color.clear)
                )
            }
            .buttonStyle(.plain)

            if showCustomInput {
                HStack {
                    TextField("Type your answer...", text: $localText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .onSubmit { submitCustomAnswer() }

                    if !localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Done") { submitCustomAnswer() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
                .padding(.leading, 36)
            }
        }
    }

    private func submitCustomAnswer() {
        let trimmed = localText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAnswerText(trimmed)
    }

    // MARK: - Free Text

    private var freeTextInput: some View {
        HStack {
            TextField("Type your answer...", text: $localText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .onSubmit {
                    if !localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        onAnswerText(localText)
                    }
                }

            if !localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Done") {
                    onAnswerText(localText)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Confirmation

    private var confirmationToggle: some View {
        HStack(spacing: 12) {
            Button {
                onAnswerOption(0)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: question.selectedOptionIndex == 0 ? "largecircle.fill.circle" : "circle")
                    Text("Yes")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(question.selectedOptionIndex == 0 ? Color.green.opacity(0.1) : Color.clear)
                )
            }
            .buttonStyle(.plain)

            Button {
                onAnswerOption(1)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: question.selectedOptionIndex == 1 ? "largecircle.fill.circle" : "circle")
                    Text("No")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(question.selectedOptionIndex == 1 ? Color.red.opacity(0.1) : Color.clear)
                )
            }
            .buttonStyle(.plain)
        }
    }
}
