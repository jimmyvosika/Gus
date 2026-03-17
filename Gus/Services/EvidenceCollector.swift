import Foundation

struct EvidenceCollector: Sendable {

    /// Collect evidence from step execution results.
    static func collect(
        writtenFiles: [String],
        commandResults: [(command: String, exitCode: Int32, output: String)],
        preExistingFiles: [String] = [],
        projectFolder: String
    ) -> [EvidenceEntry] {
        let now = Date()
        var entries: [EvidenceEntry] = []
        let preExistingSet = Set(preExistingFiles)

        // File evidence
        var createdPaths: [String] = []
        var modifiedPaths: [String] = []

        for path in writtenFiles {
            let fm = FileManager.default
            guard fm.fileExists(atPath: path) else {
                entries.append(EvidenceEntry(
                    evidence: .textSnippet(label: "missing-file", content: "Expected file not found: \(path)"),
                    collectedAt: now
                ))
                continue
            }

            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? UInt64, size > 0 else {
                entries.append(EvidenceEntry(
                    evidence: .textSnippet(label: "empty-file", content: "File is empty: \(path)"),
                    collectedAt: now
                ))
                continue
            }

            // Classify as created vs modified
            if preExistingSet.contains(path) {
                modifiedPaths.append(path)
            } else {
                createdPaths.append(path)
            }

            // Magic byte validation for binary file types
            let url = URL(fileURLWithPath: path)
            let ext = url.pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "gif", "webp", "pdf"].contains(ext) {
                validateMagicBytes(path: path, ext: ext, entries: &entries, now: now)
            }
        }

        if !createdPaths.isEmpty {
            entries.append(EvidenceEntry(evidence: .filesCreated(createdPaths), collectedAt: now))
        }
        if !modifiedPaths.isEmpty {
            entries.append(EvidenceEntry(evidence: .filesModified(modifiedPaths), collectedAt: now))
        }

        // Command evidence
        for cmd in commandResults {
            let summary = String(cmd.output.prefix(500))
            // Widen Int32 → Int for Codable simplicity
            entries.append(EvidenceEntry(
                evidence: .commandOutput(command: cmd.command, exitCode: Int(cmd.exitCode), summary: summary),
                collectedAt: now
            ))

            // Try to extract test results from command output
            if let testResult = TestResultParser.parse(output: cmd.output) {
                entries.append(EvidenceEntry(
                    evidence: .testResults(passed: testResult.passed, failed: testResult.failed, skipped: testResult.skipped),
                    collectedAt: now
                ))
            }
        }

        return entries
    }

    /// Format evidence entries as a human-readable summary for the Phase B verification prompt.
    static func formatSummary(entries: [EvidenceEntry]) -> String {
        guard !entries.isEmpty else { return "No evidence collected." }

        var lines: [String] = []
        for entry in entries {
            switch entry.evidence {
            case .testResults(let passed, let failed, let skipped):
                lines.append("- Test results: \(passed) passed, \(failed) failed, \(skipped) skipped")
            case .filesCreated(let paths):
                let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }
                lines.append("- Files created: \(paths.count) (\(names.joined(separator: ", ")))")
            case .filesModified(let paths):
                let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }
                lines.append("- Files modified: \(paths.count) (\(names.joined(separator: ", ")))")
            case .metric(let name, let before, let after):
                if let before {
                    lines.append("- Metric \(name): \(before) → \(after)")
                } else {
                    lines.append("- Metric \(name): \(after)")
                }
            case .commandOutput(let cmd, let exitCode, let summary):
                let truncated = summary.count > 100 ? String(summary.prefix(100)) + "..." : summary
                lines.append("- Command: \"\(cmd)\" → exit \(exitCode) (\(truncated))")
            case .textSnippet(let label, let content):
                lines.append("- \(label): \(content)")
            case .url(let label, let url):
                lines.append("- \(label): \(url)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private static func validateMagicBytes(path: String, ext: String, entries: inout [EvidenceEntry], now: Date) {
        guard let data = FileManager.default.contents(atPath: path), data.count >= 4 else { return }
        let bytes = [UInt8](data.prefix(min(data.count, 12)))

        let valid: Bool
        switch ext {
        case "jpg", "jpeg": valid = bytes[0] == 0xFF && bytes[1] == 0xD8
        case "png": valid = bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
        case "gif": valid = bytes.count >= 4 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38
        case "webp": valid = bytes.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50
        case "pdf": valid = bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46
        default: valid = true
        }

        if !valid {
            let name = URL(fileURLWithPath: path).lastPathComponent
            entries.append(EvidenceEntry(
                evidence: .textSnippet(label: "invalid-file", content: "File has invalid magic bytes for .\(ext): \(name)"),
                collectedAt: now
            ))
        }

        // Check if binary file is actually HTML (common download failure)
        if data.count < 1000, let text = String(data: data.prefix(200), encoding: .utf8),
           text.lowercased().contains("<html") || text.lowercased().contains("<!doctype") {
            let name = URL(fileURLWithPath: path).lastPathComponent
            entries.append(EvidenceEntry(
                evidence: .textSnippet(label: "invalid-file", content: "File appears to be HTML, not .\(ext): \(name) (download likely failed)"),
                collectedAt: now
            ))
        }
    }
}
