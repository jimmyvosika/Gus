import Foundation

// MARK: - Time Bucket

enum TimeBucket: Int, CaseIterable, Codable, Sendable {
    case daytime = 1
    case evening = 2
    case weekend = 4

    var label: String {
        switch self {
        case .daytime: "Daytime"
        case .evening: "Evening"
        case .weekend: "Weekend"
        }
    }

    func isIn(mask: Int) -> Bool {
        (mask & rawValue) != 0
    }

    /// All buckets combined mask
    static let allMask = 7 // 1|2|4
}

// MARK: - Weekday

enum Weekday: Int, CaseIterable, Codable, Sendable {
    case monday    = 1
    case tuesday   = 2
    case wednesday = 4
    case thursday  = 8
    case friday    = 16
    case saturday  = 32
    case sunday    = 64

    var label: String {
        switch self {
        case .monday:    "Mon"
        case .tuesday:   "Tue"
        case .wednesday: "Wed"
        case .thursday:  "Thu"
        case .friday:    "Fri"
        case .saturday:  "Sat"
        case .sunday:    "Sun"
        }
    }

    func isIn(mask: Int) -> Bool {
        (mask & rawValue) != 0
    }

    /// Mon-Fri mask
    static let weekdays = 1 | 2 | 4 | 8 | 16 // 31

    /// Sat-Sun mask
    static let weekendDays = 32 | 64 // 96

    /// All days mask
    static let allDays = 127

    /// Convert Foundation Calendar weekday (1=Sun..7=Sat) to Weekday
    static func from(calendarWeekday: Int) -> Weekday? {
        switch calendarWeekday {
        case 1: .sunday
        case 2: .monday
        case 3: .tuesday
        case 4: .wednesday
        case 5: .thursday
        case 6: .friday
        case 7: .saturday
        default: nil
        }
    }
}

// MARK: - Runner State

enum RunnerState: Equatable, Sendable {
    case idle
    case running(projectID: UUID, startedAt: Date, remainingSeconds: Int)
    case paused(projectID: UUID, remainingSeconds: Int)

    var isIdle: Bool {
        if case .idle = self { return true }
        return false
    }

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    var currentProjectID: UUID? {
        switch self {
        case .idle: nil
        case .running(let id, _, _): id
        case .paused(let id, _): id
        }
    }

    var remainingSeconds: Int? {
        switch self {
        case .idle: nil
        case .running(_, _, let s): s
        case .paused(_, let s): s
        }
    }
}

// MARK: - Enforcement Mode

enum EnforcementMode: String, Codable, CaseIterable, Sendable {
    case hard
    case soft

    var label: String {
        switch self {
        case .hard: "Hard (strict buckets)"
        case .soft: "Soft (prefer buckets)"
        }
    }
}

// MARK: - Carryover Mode

enum CarryoverMode: String, Codable, CaseIterable, Sendable {
    case none
    case limited
    case full

    var description: String {
        switch self {
        case .none: "None"
        case .limited: "Limited"
        case .full: "Full"
        }
    }
}

// MARK: - Queue Item Status

enum QueueItemStatus: String, Codable, CaseIterable, Sendable {
    case queued
    case active
    case done
    case skipped
}

// MARK: - Weekend Definition

enum WeekendDefinition: Int, Codable, CaseIterable, Sendable {
    case saturdaySunday = 0
    case fridayEveningToSunday = 1

    var label: String {
        switch self {
        case .saturdaySunday: "Sat–Sun"
        case .fridayEveningToSunday: "Fri evening–Sun"
        }
    }
}

// MARK: - Task Owner

enum TaskOwner: String, Codable, CaseIterable, Sendable {
    case human = "human"
    case ai = "ai"
    case waitingOnHuman = "waiting"

    var label: String {
        switch self {
        case .human: "Human"
        case .ai: "AI"
        case .waitingOnHuman: "Waiting on Human"
        }
    }

    var icon: String {
        switch self {
        case .human: "person.fill"
        case .ai: "sparkle"
        case .waitingOnHuman: "hourglass"
        }
    }
}

// MARK: - Task Progress

enum TaskProgress: String, Codable, CaseIterable, Sendable {
    case fresh = "fresh"
    case investigating = "investigating"
    case inProgress = "in_progress"
    case awaitingReview = "awaiting_review"
    case awaitingHuman = "awaiting_human"
    case paused = "paused"
    case done = "done"

    var label: String {
        switch self {
        case .fresh: "Fresh"
        case .investigating: "Investigating"
        case .inProgress: "In Progress"
        case .awaitingReview: "Awaiting Review"
        case .awaitingHuman: "Needs Answer"
        case .paused: "Paused"
        case .done: "Done"
        }
    }

    var icon: String {
        switch self {
        case .fresh: "sparkles"
        case .investigating: "magnifyingglass"
        case .inProgress: "circle.lefthalf.filled"
        case .awaitingReview: "eye"
        case .awaitingHuman: "questionmark.bubble"
        case .paused: "pause.circle.fill"
        case .done: "checkmark.circle.fill"
        }
    }
}

// MARK: - Agent Step Status

enum AgentStepStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case running
    case paused
    case completed
    case failed
    case skipped

    var label: String {
        switch self {
        case .pending: "Pending"
        case .running: "Running"
        case .paused: "Paused"
        case .completed: "Completed"
        case .failed: "Failed"
        case .skipped: "Skipped"
        }
    }

    var icon: String {
        switch self {
        case .pending: "circle"
        case .running: "play.circle.fill"
        case .paused: "pause.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .skipped: "forward.fill"
        }
    }
}

// MARK: - Resource Weight

enum ResourceWeight: String, Codable, CaseIterable, Sendable {
    case lightweight
    case moderate
    case heavyweight

    var label: String {
        switch self {
        case .lightweight: "Lightweight"
        case .moderate: "Moderate"
        case .heavyweight: "Heavyweight"
        }
    }

    var icon: String {
        switch self {
        case .lightweight: "leaf"
        case .moderate: "gauge.with.dots.needle.50percent"
        case .heavyweight: "flame"
        }
    }

    var capacityUnits: Int {
        switch self {
        case .lightweight: 1
        case .moderate: 2
        case .heavyweight: 4
        }
    }
}

// MARK: - Message Sender

enum MessageSender: String, Codable, CaseIterable, Sendable {
    case ai
    case human
    case system
}

// MARK: - Task Message Type

enum TaskMessageType: String, Codable, CaseIterable, Sendable {
    case summary
    case question
    case status
    case text
    case artifact
    case error
    case plan
    case verification

    var label: String {
        switch self {
        case .summary: "Summary"
        case .question: "Question"
        case .status: "Status"
        case .text: "Message"
        case .artifact: "Artifact"
        case .error: "Error"
        case .plan: "Plan"
        case .verification: "Verification"
        }
    }
}

// MARK: - Task Filter

enum TaskFilter: String, CaseIterable, Sendable {
    case active
    case fresh
    case awaitingReview
    case aiOwned
    case snoozed
    case waitingOn
    case completed
    case all

    var label: String {
        switch self {
        case .active: "Active"
        case .fresh: "Fresh"
        case .awaitingReview: "Review"
        case .aiOwned: "AI Tasks"
        case .snoozed: "Snoozed"
        case .waitingOn: "Waiting"
        case .completed: "Completed"
        case .all: "All"
        }
    }
}

// MARK: - Default Project Colors

enum ProjectColor {
    static let blue    = "#2D7FF9"
    static let green   = "#29C07F"
    static let magenta = "#E44BD8"
    static let amber   = "#F6B73C"
    static let violet  = "#8B6CFF"

    static let defaults = [blue, green, magenta, amber, violet]
}

// MARK: - Launch Action

enum LaunchActionType: String, Codable, CaseIterable, Sendable {
    case url = "url"
    case app = "app"
    case folder = "folder"
    case command = "command"

    var label: String {
        switch self {
        case .url: "Open URL"
        case .app: "Open App"
        case .folder: "Open Folder"
        case .command: "Run Command"
        }
    }

    var icon: String {
        switch self {
        case .url: "link"
        case .app: "app.badge.fill"
        case .folder: "folder"
        case .command: "terminal"
        }
    }
}

struct ProjectLaunchAction: Codable, Identifiable, Sendable {
    var id: UUID = UUID()
    var type: LaunchActionType
    var value: String
}

// MARK: - Workbench Status

enum WorkbenchStatus: String, Codable, CaseIterable, Sendable {
    case creating
    case running
    case paused
    case stopped
    case failed

    var label: String {
        switch self {
        case .creating: "Creating"
        case .running: "Running"
        case .paused: "Paused"
        case .stopped: "Stopped"
        case .failed: "Failed"
        }
    }

    var icon: String {
        switch self {
        case .creating: "gear"
        case .running: "play.circle.fill"
        case .paused: "pause.circle.fill"
        case .stopped: "stop.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        }
    }

    var colorHex: String {
        switch self {
        case .creating: ProjectColor.amber
        case .running: ProjectColor.green
        case .paused: ProjectColor.blue
        case .stopped: "#888888"
        case .failed: "#E44B4B"
        }
    }
}

// MARK: - Transcript Format

enum TranscriptFormat: String, Codable, CaseIterable, Sendable {
    case plainText = "txt"
    case webVTT = "vtt"
    case subRip = "srt"

    var label: String {
        switch self {
        case .plainText: "Plain Text"
        case .webVTT: "WebVTT"
        case .subRip: "SubRip"
        }
    }
}

// MARK: - Transcript Status

enum TranscriptStatus: String, Codable, CaseIterable, Sendable {
    case imported
    case processing
    case completed
    case failed

    var label: String {
        switch self {
        case .imported: "Imported"
        case .processing: "Processing"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }

    var icon: String {
        switch self {
        case .imported: "doc.text"
        case .processing: "arrow.triangle.2.circlepath"
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }
}

// MARK: - Work Item Status

enum WorkItemStatus: String, Codable, CaseIterable, Sendable {
    case open
    case inProgress = "in_progress"
    case completed
    case dismissed

    var label: String {
        switch self {
        case .open: "Open"
        case .inProgress: "In Progress"
        case .completed: "Completed"
        case .dismissed: "Dismissed"
        }
    }

    var icon: String {
        switch self {
        case .open: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .completed: "checkmark.circle.fill"
        case .dismissed: "xmark.circle"
        }
    }
}

// MARK: - Output Format

enum OutputFormat: String, Codable, CaseIterable, Sendable {
    case markdown = "markdown"
    case pdf = "pdf"
    case word = "word"
    case plain = "plain"

    var label: String {
        switch self {
        case .markdown: "Markdown"
        case .pdf: "PDF"
        case .word: "Word"
        case .plain: "Plain Text"
        }
    }

    var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .pdf: "pdf"
        case .word: "docx"
        case .plain: "txt"
        }
    }

    var icon: String {
        switch self {
        case .markdown: "doc.richtext"
        case .pdf: "doc.fill"
        case .word: "doc.text.fill"
        case .plain: "doc.plaintext"
        }
    }
}

// MARK: - LLM Provider

enum LLMProvider: String, Codable, CaseIterable, Sendable {
    case claude = "claude"
    case claudeCode = "claude-code"
    case ollama = "ollama"
    case bitnet = "bitnet"
    case openai = "openai"
    case gemini = "gemini"
    case grok = "grok"

    var label: String {
        switch self {
        case .claude: "Claude (Anthropic)"
        case .claudeCode: "Claude Code (CLI)"
        case .ollama: "Ollama (Local)"
        case .bitnet: "BitNet"
        case .openai: "OpenAI"
        case .gemini: "Gemini (Google)"
        case .grok: "Grok (xAI)"
        }
    }

    var icon: String {
        switch self {
        case .claude, .claudeCode: "sparkle"
        case .ollama: "desktopcomputer"
        case .bitnet: "cpu"
        case .openai: "brain.head.profile"
        case .gemini: "diamond"
        case .grok: "bolt"
        }
    }

    var logoImageName: String? {
        switch self {
        case .claude, .claudeCode: "logo-claude"
        case .ollama: "logo-ollama"
        case .bitnet: nil
        case .openai: "logo-openai"
        case .gemini: "logo-gemini"
        case .grok: "logo-grok"
        }
    }

    var brandColor: String {
        switch self {
        case .claude, .claudeCode: "#D97757"
        case .ollama: "#808080"
        case .bitnet: "#0078D4"
        case .openai: "#10A37F"
        case .gemini: "#4285F4"
        case .grok: "#999999"
        }
    }

    /// Whether this provider requires an API key stored in KeychainHelper
    var requiresAPIKey: Bool {
        switch self {
        case .claude, .openai, .gemini, .grok: true
        case .claudeCode, .ollama, .bitnet: false
        }
    }

    /// Whether this provider supports CLI-based file-access execution
    var supportsCLI: Bool {
        switch self {
        case .claudeCode: true
        default: false
        }
    }

    /// Built-in fallback model name for API-based providers.
    /// Prefer `defaultModel` which checks user overrides first.
    var builtInModel: String {
        switch self {
        case .claude: "claude-sonnet-4-20250514"
        case .claudeCode: ""
        case .ollama: "llama3"
        case .bitnet: "bitnet-b1.58-2b-4t"
        case .openai: "gpt-4o"
        case .gemini: "gemini-2.5-flash"
        case .grok: "grok-3"
        }
    }

    /// UserDefaults key for the user-configured model override.
    private var modelOverrideKey: String { "llm.model.\(rawValue)" }

    /// Resolved model name: user override from Settings → AI Providers, falling back to built-in default.
    var defaultModel: String {
        let override = UserDefaults.standard.string(forKey: modelOverrideKey) ?? ""
        return override.isEmpty ? builtInModel : override
    }

    /// Save a user-chosen model name (empty string resets to built-in default).
    static func setModelOverride(_ model: String, for provider: LLMProvider) {
        UserDefaults.standard.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: provider.modelOverrideKey)
    }

    /// KeychainHelper key for this provider's API key, if applicable
    var apiKeychainKey: KeychainHelper.Key? {
        switch self {
        case .claude: .claudeAPIKey
        case .openai: .openaiAPIKey
        case .gemini: .geminiAPIKey
        case .grok: .grokAPIKey
        case .claudeCode, .ollama, .bitnet: nil
        }
    }

    /// Providers available for overnight queue execution (CLI + API providers with keys)
    static var overnightProviders: [LLMProvider] {
        [.claudeCode, .openai, .gemini, .grok]
    }
}

// MARK: - Overnight Batch Status

enum OvernightBatchStatus: String, Codable, CaseIterable, Sendable {
    case idle
    case running
    case completed
    case failed
    case reviewed

    var label: String {
        switch self {
        case .idle: "Idle"
        case .running: "Running"
        case .completed: "Completed"
        case .failed: "Failed"
        case .reviewed: "Reviewed"
        }
    }

    var icon: String {
        switch self {
        case .idle: "moon"
        case .running: "moon.fill"
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .reviewed: "eye.fill"
        }
    }
}

// MARK: - Tonight Queue Execution Type

enum TonightExecutionType: String, Codable, CaseIterable, Sendable {
    case shell
    case agent

    var label: String {
        switch self {
        case .shell: "Shell Command"
        case .agent: "Claude Code Agent"
        }
    }

    var icon: String {
        switch self {
        case .shell: "terminal"
        case .agent: "sparkle"
        }
    }
}

// MARK: - Tonight Queue Status

enum TonightQueueStatus: String, Codable, CaseIterable, Sendable {
    case queued
    case running
    case completed
    case failed
    case skipped

    var label: String {
        switch self {
        case .queued: "Queued"
        case .running: "Running"
        case .completed: "Completed"
        case .failed: "Failed"
        case .skipped: "Skipped"
        }
    }

    var icon: String {
        switch self {
        case .queued: "clock"
        case .running: "play.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .skipped: "forward.fill"
        }
    }
}

// MARK: - Email Provider

enum EmailProvider: String, Codable, CaseIterable, Sendable {
    case gmail
    case outlook

    var label: String {
        switch self {
        case .gmail: "Gmail"
        case .outlook: "Outlook"
        }
    }

    var icon: String {
        switch self {
        case .gmail: "envelope.fill"
        case .outlook: "envelope.badge.fill"
        }
    }
}

// MARK: - Email Type

enum EmailType: String, Codable, CaseIterable, Sendable {
    case personal
    case business
    case newsletter
    case marketing
    case notification
    case order
    case social
    case spam

    var label: String {
        switch self {
        case .personal: "Personal"
        case .business: "Business"
        case .newsletter: "Newsletter"
        case .marketing: "Marketing"
        case .notification: "Notification"
        case .order: "Order"
        case .social: "Social"
        case .spam: "Spam"
        }
    }

    var icon: String {
        switch self {
        case .personal: "person.fill"
        case .business: "briefcase.fill"
        case .newsletter: "newspaper.fill"
        case .marketing: "megaphone.fill"
        case .notification: "bell.fill"
        case .order: "bag.fill"
        case .social: "person.2.fill"
        case .spam: "xmark.bin.fill"
        }
    }
}

// MARK: - Email Tone

enum EmailTone: String, Codable, CaseIterable, Sendable {
    case formal
    case casual
    case urgent
    case friendly
    case neutral

    var label: String {
        switch self {
        case .formal: "Formal"
        case .casual: "Casual"
        case .urgent: "Urgent"
        case .friendly: "Friendly"
        case .neutral: "Neutral"
        }
    }

    var icon: String {
        switch self {
        case .formal: "textformat"
        case .casual: "face.smiling"
        case .urgent: "exclamationmark.triangle.fill"
        case .friendly: "hand.wave.fill"
        case .neutral: "minus.circle"
        }
    }
}

// MARK: - Email Urgency

enum EmailUrgency: String, Codable, CaseIterable, Sendable {
    case high
    case medium
    case low
    case none

    var label: String {
        switch self {
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        case .none: "None"
        }
    }

    var icon: String {
        switch self {
        case .high: "exclamationmark.3"
        case .medium: "exclamationmark.2"
        case .low: "exclamationmark"
        case .none: "minus"
        }
    }
}

// MARK: - Email Sync Status

enum EmailSyncStatus: String, Codable, CaseIterable, Sendable {
    case idle
    case syncing
    case error

    var label: String {
        switch self {
        case .idle: "Idle"
        case .syncing: "Syncing"
        case .error: "Error"
        }
    }

    var icon: String {
        switch self {
        case .idle: "checkmark.circle"
        case .syncing: "arrow.triangle.2.circlepath"
        case .error: "exclamationmark.triangle.fill"
        }
    }
}

// MARK: - Email Filter Action

enum EmailFilterAction: String, Codable, CaseIterable, Sendable {
    case archive
    case delete
    case markRead
    case label
    case move
    case star

    var label: String {
        switch self {
        case .archive: "Archive"
        case .delete: "Delete"
        case .markRead: "Mark Read"
        case .label: "Label"
        case .move: "Move"
        case .star: "Star"
        }
    }

    var icon: String {
        switch self {
        case .archive: "archivebox"
        case .delete: "trash"
        case .markRead: "envelope.open"
        case .label: "tag"
        case .move: "folder"
        case .star: "star"
        }
    }
}

// MARK: - Curated Project Emojis

enum ProjectEmoji {
    static let all: [String] = [
        "💼", "📊", "🏠", "🔧", "📝", "🎨", "💻", "📚", "🏋️", "🎯",
        "🚀", "📱", "🎵", "📸", "🌱", "⚡", "🔬", "✏️", "🧹", "💡",
        "🎮", "🍳", "📦", "🗂️", "🛠️", "📐", "🧪", "🎓", "💰", "🏗️"
    ]

    /// Pick a random emoji not already in use
    static func randomUnused(excluding used: [String]) -> String {
        let available = all.filter { !used.contains($0) }
        return available.randomElement() ?? all.randomElement() ?? "📝"
    }
}

// MARK: - Intake Question Type

enum IntakeQuestionType: String, Codable, CaseIterable, Sendable {
    case multipleChoice = "multiple_choice"
    case freeText = "free_text"
    case confirmation = "confirmation"

    var label: String {
        switch self {
        case .multipleChoice: "Multiple Choice"
        case .freeText: "Free Text"
        case .confirmation: "Yes / No"
        }
    }

    var icon: String {
        switch self {
        case .multipleChoice: "list.bullet"
        case .freeText: "text.cursor"
        case .confirmation: "checkmark.square"
        }
    }
}

// MARK: - Task Scope

enum TaskScope: String, Codable, CaseIterable, Sendable {
    case quick = "quick"           // ~5 minutes
    case overnight = "overnight"   // ~4 hours
    case multiDay = "multi_day"    // 1-7 days

    var label: String {
        switch self {
        case .quick: "Quick"
        case .overnight: "Overnight"
        case .multiDay: "Multi-Day"
        }
    }

    var icon: String {
        switch self {
        case .quick: "bolt.fill"
        case .overnight: "moon.fill"
        case .multiDay: "calendar"
        }
    }

    var estimateDescription: String {
        switch self {
        case .quick: "~5 minutes"
        case .overnight: "~4 hours"
        case .multiDay: "1-7 days"
        }
    }
}

// MARK: - Personality Category

enum PersonalityCategory: String, Codable, CaseIterable, Sendable {
    case ideation = "ideation"
    case engineering = "engineering"
    case research = "research"
    case strategy = "strategy"
    case qualityControl = "quality_control"

    var label: String {
        switch self {
        case .ideation: "Idea Generation"
        case .engineering: "Engineering"
        case .research: "Research"
        case .strategy: "Business Strategy"
        case .qualityControl: "Quality Control"
        }
    }

    var icon: String {
        switch self {
        case .ideation: "lightbulb"
        case .engineering: "wrench.and.screwdriver"
        case .research: "magnifyingglass"
        case .strategy: "chart.line.uptrend.xyaxis"
        case .qualityControl: "checkmark.shield"
        }
    }
}

// MARK: - Channel Message Type

enum ChannelMessageType: String, Codable, Sendable {
    case proposal = "proposal"
    case critique = "critique"
    case question = "question"
    case answer = "answer"
    case vote = "vote"
    case consensus = "consensus"
    case status = "status"
    case humanDirective = "human_directive"
}

// MARK: - Council Phase

enum CouncilPhase: String, Codable, Sendable {
    case assembling = "assembling"
    case proposing = "proposing"
    case debating = "debating"
    case voting = "voting"
    case executing = "executing"
    case delivering = "delivering"
    case completed = "completed"
    case failed = "failed"

    var label: String {
        switch self {
        case .assembling: "Assembling Team"
        case .proposing: "Proposals"
        case .debating: "Debating"
        case .voting: "Voting"
        case .executing: "Executing"
        case .delivering: "Delivering"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }

    var icon: String {
        switch self {
        case .assembling: "person.3"
        case .proposing: "doc.text"
        case .debating: "bubble.left.and.bubble.right"
        case .voting: "hand.thumbsup"
        case .executing: "gearshape.2"
        case .delivering: "shippingbox"
        case .completed: "checkmark.circle"
        case .failed: "xmark.circle"
        }
    }
}

// MARK: - Idle Level

enum IdleLevel: String, Codable, CaseIterable, Sendable {
    case active = "active"
    case idle = "idle"
    case deepIdle = "deep_idle"

    var label: String {
        switch self {
        case .active: "Active"
        case .idle: "Idle"
        case .deepIdle: "Deep Idle"
        }
    }

    var icon: String {
        switch self {
        case .active: "person.fill"
        case .idle: "moon.fill"
        case .deepIdle: "moon.stars.fill"
        }
    }
}
