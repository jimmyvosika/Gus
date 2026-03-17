import Foundation

enum StepEvidence: Codable, Sendable, Equatable {
    case testResults(passed: Int, failed: Int, skipped: Int)
    case filesCreated([String])
    case filesModified([String])
    case metric(name: String, before: Double?, after: Double)
    case commandOutput(command: String, exitCode: Int, summary: String)
    case textSnippet(label: String, content: String)
    case url(label: String, url: String)
}

struct EvidenceEntry: Codable, Sendable, Equatable {
    let evidence: StepEvidence
    let collectedAt: Date
}
