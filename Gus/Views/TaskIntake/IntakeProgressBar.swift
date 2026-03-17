import SwiftUI

/// Horizontal step indicator for the task intake flow.
///
/// Shows: Project → Describe → Q&A → Review → Execute → Done
/// Current step is highlighted, completed steps show checkmarks.
struct IntakeProgressBar: View {
    let state: TaskIntakeViewModel.IntakeState

    private var steps: [(label: String, icon: String)] {
        [
            ("Project", "folder"),
            ("Describe", "text.cursor"),
            ("Q&A", "questionmark.circle"),
            ("Review", "doc.text.magnifyingglass"),
            ("Execute", "play.circle"),
            ("Done", "checkmark.circle"),
        ]
    }

    private var currentIndex: Int {
        switch state {
        case .projectSelection: 0
        case .taskDescription: 1
        case .scanning, .questioning: 2
        case .scopeReview: 3
        case .queued, .executing: 4
        case .completed: 5
        case .failed: 4
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 4) {
                    if index < currentIndex {
                        // Completed
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                    } else if index == currentIndex {
                        // Current
                        Image(systemName: step.icon)
                            .foregroundStyle(Color.accentColor)
                            .font(.caption)
                    } else {
                        // Future
                        Image(systemName: step.icon)
                            .foregroundStyle(.tertiary)
                            .font(.caption)
                    }

                    Text(step.label)
                        .font(.caption2)
                        .foregroundStyle(index <= currentIndex ? .primary : .tertiary)
                        .fontWeight(index == currentIndex ? .semibold : .regular)
                }

                if index < steps.count - 1 {
                    Spacer()
                    Rectangle()
                        .fill(index < currentIndex ? Color.green.opacity(0.5) : Color.secondary.opacity(0.2))
                        .frame(height: 1)
                    Spacer()
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
}
