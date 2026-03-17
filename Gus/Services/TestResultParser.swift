import Foundation

struct TestResultParser: Sendable {
    struct Result: Sendable, Equatable {
        let passed: Int
        let failed: Int
        let skipped: Int
    }

    /// Attempts to parse test results from command output.
    /// Returns nil if no recognized test output pattern is found.
    static func parse(output: String) -> Result? {
        // Try xcodebuild format: "Executed N tests, with N failures"
        // Note: xcodebuild has no explicit "passed" count — compute as total - failed
        if let xcode = parseXcodebuild(output) { return xcode }

        // Try pytest format: "N passed, N failed, N skipped"
        if let pytest = parsePytest(output) { return pytest }

        // Try Jest/Vitest format: "Tests: N passed, N failed, N skipped, N total"
        if let jest = parseJest(output) { return jest }

        return nil
    }

    // MARK: - Private Parsers

    private static func parseXcodebuild(_ output: String) -> Result? {
        // Pattern: "Executed 45 tests, with 2 failures"
        let pattern = #"Executed (\d+) tests?, with (\d+) failures?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              match.numberOfRanges >= 3,
              let totalRange = Range(match.range(at: 1), in: output),
              let failedRange = Range(match.range(at: 2), in: output),
              let total = Int(output[totalRange]),
              let failed = Int(output[failedRange]) else {
            return nil
        }
        return Result(passed: total - failed, failed: failed, skipped: 0)
    }

    private static func parsePytest(_ output: String) -> Result? {
        // Pattern: "N passed" (required), optionally "N failed", "N skipped"
        let passedPattern = #"(\d+) passed"#
        guard let passedRegex = try? NSRegularExpression(pattern: passedPattern),
              let passedMatch = passedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let passedRange = Range(passedMatch.range(at: 1), in: output),
              let passed = Int(output[passedRange]) else {
            return nil
        }

        // Only count as pytest if it has ====== markers (definitive pytest signature)
        guard output.contains("======") else {
            return nil
        }

        var failed = 0
        let failedPattern = #"(\d+) failed"#
        if let failedRegex = try? NSRegularExpression(pattern: failedPattern),
           let failedMatch = failedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let failedRange = Range(failedMatch.range(at: 1), in: output) {
            failed = Int(output[failedRange]) ?? 0
        }

        var skipped = 0
        let skippedPattern = #"(\d+) skipped"#
        if let skippedRegex = try? NSRegularExpression(pattern: skippedPattern),
           let skippedMatch = skippedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let skippedRange = Range(skippedMatch.range(at: 1), in: output) {
            skipped = Int(output[skippedRange]) ?? 0
        }

        return Result(passed: passed, failed: failed, skipped: skipped)
    }

    private static func parseJest(_ output: String) -> Result? {
        // Pattern: "Tests:  N passed, N failed, N skipped, N total" or "Tests: N passed, N total"
        guard output.contains("Tests:") else { return nil }

        let passedPattern = #"Tests:\s+(\d+) passed"#
        guard let passedRegex = try? NSRegularExpression(pattern: passedPattern),
              let passedMatch = passedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let passedRange = Range(passedMatch.range(at: 1), in: output),
              let passed = Int(output[passedRange]) else {
            return nil
        }

        var failed = 0
        let failedPattern = #"(\d+) failed"#
        if let failedRegex = try? NSRegularExpression(pattern: failedPattern),
           let failedMatch = failedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let failedRange = Range(failedMatch.range(at: 1), in: output) {
            failed = Int(output[failedRange]) ?? 0
        }

        var skipped = 0
        let skippedPattern = #"(\d+) skipped"#
        if let skippedRegex = try? NSRegularExpression(pattern: skippedPattern),
           let skippedMatch = skippedRegex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let skippedRange = Range(skippedMatch.range(at: 1), in: output) {
            skipped = Int(output[skippedRange]) ?? 0
        }

        return Result(passed: passed, failed: failed, skipped: skipped)
    }
}
