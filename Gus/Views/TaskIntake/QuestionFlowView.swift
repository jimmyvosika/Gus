import SwiftUI

/// Container view for a round of intake questions.
///
/// Shows questions vertically with a "Just figure it out" escape hatch
/// and a "Next" button to proceed after answering all questions.
struct QuestionFlowView: View {
    @Bindable var viewModel: TaskIntakeViewModel

    var body: some View {
        VStack(spacing: 0) {
            // Round indicator
            HStack {
                Text("Round \(viewModel.questionRound) of \(viewModel.intakeEngine_maxRounds)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.1), in: Capsule())
                Spacer()
            }
            .padding(.horizontal)
            .padding(.top, 12)

            // Questions
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(viewModel.currentQuestions, id: \.id) { question in
                        IntakeQuestionCard(
                            question: question,
                            onAnswerOption: { index in
                                viewModel.answerQuestion(question, optionIndex: index)
                            },
                            onAnswerText: { text in
                                viewModel.answerQuestionFreeText(question, text: text)
                            }
                        )
                    }
                }
                .padding()
            }

            Divider()

            // Bottom section — changes based on state
            if viewModel.isGeneratingQuestions {
                // Bold processing bar while generating next round of questions
                generatingQuestionsBar
            } else if viewModel.isDeterminingScope {
                // Prominent processing indicator
                processingBar
            } else if viewModel.readyToProceed {
                // All questions answered — show additional notes + Continue
                readyBar
            } else {
                // Questions still being answered
                defaultBar
            }
        }
    }

    // MARK: - Bottom Bar States

    /// Default bar while questions are still being answered.
    private var defaultBar: some View {
        HStack {
            Button {
                viewModel.skipAllQuestions()
            } label: {
                Label("Just figure it out", systemImage: "sparkles")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Skip remaining questions — Gus will make reasonable choices for you")

            Spacer()
        }
        .padding()
    }

    /// Bar shown when all questions are answered — additional notes + Continue.
    private var readyBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("All questions answered")
                    .font(.subheadline.bold())
                Spacer()
            }

            TextEditor(text: $viewModel.additionalNotes)
                .font(.body)
                .frame(minHeight: 40, maxHeight: 80)
                .padding(6)
                .background(Color(.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if viewModel.additionalNotes.isEmpty {
                        Text("Anything else Gus should know? (optional)")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                }

            HStack {
                Button {
                    viewModel.skipAllQuestions()
                } label: {
                    Label("Just figure it out", systemImage: "sparkles")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.caption)

                Spacer()

                Button {
                    viewModel.proceedFromQuestions()
                } label: {
                    Label("Continue", systemImage: "arrow.right.circle.fill")
                        .font(.headline)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding()
        .background(Color.green.opacity(0.04))
    }

    /// Bold bar shown while generating the next round of questions.
    private var generatingQuestionsBar: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text("Generating questions...")
                .font(.headline)
                .foregroundStyle(.purple)
            Spacer()
        }
        .padding()
        .background(Color.purple.opacity(0.06))
    }

    /// Prominent processing indicator shown during scope determination.
    private var processingBar: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text("Analyzing your task...")
                .font(.headline)
                .foregroundStyle(Color.accentColor)
            Spacer()
        }
        .padding()
        .background(Color.accentColor.opacity(0.06))
    }
}

// MARK: - ViewModel Helper Extension

extension TaskIntakeViewModel {
    /// Expose max rounds for the view (computed from IntakeEngine).
    var intakeEngine_maxRounds: Int { 3 }
}
