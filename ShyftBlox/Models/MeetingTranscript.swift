import Foundation
import SwiftData

/// A meeting transcript imported for LLM-powered action item extraction.
@Model
final class MeetingTranscript {
    var id: UUID = UUID()
    var title: String = ""

    /// Normalized transcript text content
    var content: String = ""

    /// Source format: "txt", "vtt", "srt"
    var formatRaw: String = "txt"

    /// Processing status: "imported", "processing", "completed", "failed"
    var statusRaw: String = "imported"

    /// Number of work items extracted from this transcript
    var extractedItemCount: Int = 0

    /// Error message if processing failed
    var errorMessage: String = ""

    /// LLM provider used: "claude", "ollama"
    var providerRaw: String = "claude"

    /// Model name used for extraction (e.g. "claude-3-haiku-20240307")
    var modelName: String = ""

    /// Time taken for LLM extraction in seconds
    var processingDurationSeconds: Double = 0

    /// Raw LLM response JSON for debugging
    var rawResponseData: Data? = nil

    /// Original file name if imported from file
    var sourceFileName: String = ""

    var createdAt: Date = Date()

    // MARK: - Computed

    var format: TranscriptFormat {
        get { TranscriptFormat(rawValue: formatRaw) ?? .plainText }
        set { formatRaw = newValue.rawValue }
    }

    var status: TranscriptStatus {
        get { TranscriptStatus(rawValue: statusRaw) ?? .imported }
        set { statusRaw = newValue.rawValue }
    }

    var provider: LLMProvider {
        get { LLMProvider(rawValue: providerRaw) ?? .claude }
        set { providerRaw = newValue.rawValue }
    }

    var isProcessing: Bool { status == .processing }
    var isCompleted: Bool { status == .completed }
    var hasFailed: Bool { status == .failed }

    // MARK: - Init

    init() {
        self.id = UUID()
        self.createdAt = Date()
    }

    init(title: String, content: String, format: TranscriptFormat = .plainText) {
        self.id = UUID()
        self.title = title
        self.content = content
        self.formatRaw = format.rawValue
        self.createdAt = Date()
    }
}
