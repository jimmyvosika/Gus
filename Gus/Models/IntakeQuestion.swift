import Foundation
import SwiftData

/// A single Q&A question generated during task intake.
///
/// The IntakeEngine generates contextual questions for the user based on
/// the task description and project context. Each question can be multiple-choice,
/// free-text, or a yes/no confirmation. Questions may be auto-filled from
/// project knowledge files (`.gus/gus.md`).
@Model
final class IntakeQuestion {
    var id: UUID = UUID()
    var taskID: UUID = UUID()
    var question: String = ""
    var questionTypeRaw: String = "multiple_choice"

    /// JSON-encoded `[String]` of options for multiple-choice questions
    var optionsData: Data = Data()

    /// Index of the selected option (-1 = unanswered or custom answer)
    var selectedOptionIndex: Int = -1

    /// Free-text answer or custom answer when user picks "Other"
    var answerText: String = ""

    var isAnswered: Bool = false
    var isSkipped: Bool = false

    /// Source file name if this question was auto-answered from context
    /// e.g., "gus.md", "README.md". Empty string means not auto-filled.
    var autoFilledFrom: String = ""

    /// Why this question matters (shown as tooltip)
    var reason: String = ""

    var sortOrder: Int = 0
    var round: Int = 1
    var createdAt: Date = Date()

    // MARK: - Computed Properties

    var questionType: IntakeQuestionType {
        get { IntakeQuestionType(rawValue: questionTypeRaw) ?? .multipleChoice }
        set { questionTypeRaw = newValue.rawValue }
    }

    var options: [String] {
        get { (try? JSONDecoder().decode([String].self, from: optionsData)) ?? [] }
        set { optionsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var isAutoFilled: Bool {
        !autoFilledFrom.isEmpty
    }

    /// The resolved answer text, whether from option selection or free text
    var resolvedAnswer: String {
        if isSkipped { return "(skipped)" }
        if selectedOptionIndex >= 0, selectedOptionIndex < options.count {
            return options[selectedOptionIndex]
        }
        return answerText
    }

    // MARK: - Init

    init(taskID: UUID, question: String, questionType: IntakeQuestionType = .multipleChoice, options: [String] = [], reason: String = "", round: Int = 1, sortOrder: Int = 0) {
        self.id = UUID()
        self.taskID = taskID
        self.question = question
        self.questionTypeRaw = questionType.rawValue
        self.optionsData = (try? JSONEncoder().encode(options)) ?? Data()
        self.reason = reason
        self.round = round
        self.sortOrder = sortOrder
        self.createdAt = Date()
    }
}
