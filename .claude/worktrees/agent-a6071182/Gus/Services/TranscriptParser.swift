import Foundation

/// Pure transcript parsing — detects format, parses lines, and normalizes text.
/// No side effects, no dependencies.
struct TranscriptParser {

    struct ParsedLine: Sendable {
        let speaker: String?
        let text: String
        let timestamp: String?
    }

    struct ParsedTranscript: Sendable {
        let lines: [ParsedLine]
        let normalizedText: String
    }

    // MARK: - Format Detection

    /// Detect transcript format from filename extension.
    static func detectFormat(filename: String) -> TranscriptFormat {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "vtt", "webvtt": return .webVTT
        case "srt": return .subRip
        default: return .plainText
        }
    }

    // MARK: - Parsing

    /// Parse transcript content into structured lines and normalized text.
    static func parse(content: String, format: TranscriptFormat) -> ParsedTranscript {
        let lines: [ParsedLine]
        switch format {
        case .plainText: lines = parsePlainText(content)
        case .webVTT: lines = parseWebVTT(content)
        case .subRip: lines = parseSubRip(content)
        }
        return ParsedTranscript(lines: lines, normalizedText: normalize(lines))
    }

    // MARK: - Plain Text

    /// Parse plain text transcript. Detects "Speaker: text" pattern.
    static func parsePlainText(_ content: String) -> [ParsedLine] {
        let rawLines = content.components(separatedBy: .newlines)
        var result: [ParsedLine] = []

        // Pattern: "Speaker Name: text here"
        let speakerRegex = try? NSRegularExpression(pattern: #"^([A-Za-z ]{1,40}):\s+(.+)$"#)

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if let regex = speakerRegex,
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let speakerRange = Range(match.range(at: 1), in: trimmed),
               let textRange = Range(match.range(at: 2), in: trimmed) {
                result.append(ParsedLine(
                    speaker: String(trimmed[speakerRange]),
                    text: String(trimmed[textRange]),
                    timestamp: nil
                ))
            } else {
                result.append(ParsedLine(speaker: nil, text: trimmed, timestamp: nil))
            }
        }

        return result
    }

    // MARK: - WebVTT

    /// Parse WebVTT (.vtt) transcript. Handles `WEBVTT` header, cue timestamps, and `<v Speaker>` tags.
    static func parseWebVTT(_ content: String) -> [ParsedLine] {
        let rawLines = content.components(separatedBy: .newlines)
        var result: [ParsedLine] = []
        var currentTimestamp: String? = nil

        // Timestamp pattern: "00:00:00.000 --> 00:00:05.000"
        let timestampRegex = try? NSRegularExpression(pattern: #"^\d{2}:\d{2}[:\.]?\d{0,2}\.\d{3}\s*-->\s*\d{2}:\d{2}[:\.]?\d{0,2}\.\d{3}"#)
        // Voice tag: "<v Speaker Name>text</v>" or "<v Speaker Name>text"
        let voiceRegex = try? NSRegularExpression(pattern: #"<v\s+([^>]+)>(.+?)(?:</v>)?$"#)

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip WEBVTT header, NOTE lines, empty lines
            if trimmed.isEmpty || trimmed.hasPrefix("WEBVTT") || trimmed.hasPrefix("NOTE") {
                continue
            }

            // Check for timestamp line
            if let regex = timestampRegex,
               regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil {
                currentTimestamp = trimmed
                continue
            }

            // Skip numeric cue identifiers
            if let _ = Int(trimmed) { continue }

            // Parse voice tag or plain text
            var speaker: String? = nil
            var text = trimmed

            if let regex = voiceRegex,
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let speakerRange = Range(match.range(at: 1), in: trimmed),
               let textRange = Range(match.range(at: 2), in: trimmed) {
                speaker = String(trimmed[speakerRange])
                text = String(trimmed[textRange])
            }

            // Strip any remaining HTML-like tags
            text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)

            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }

            result.append(ParsedLine(
                speaker: speaker,
                text: text.trimmingCharacters(in: .whitespaces),
                timestamp: currentTimestamp
            ))

            currentTimestamp = nil
        }

        return result
    }

    // MARK: - SubRip (.srt)

    /// Parse SubRip (.srt) transcript. Handles numbered cue blocks with timestamps.
    static func parseSubRip(_ content: String) -> [ParsedLine] {
        // Split into cue blocks (separated by blank lines)
        let blocks = content.components(separatedBy: "\n\n")
        var result: [ParsedLine] = []

        // Timestamp pattern: "00:00:00,000 --> 00:00:05,000"
        let timestampRegex = try? NSRegularExpression(pattern: #"^\d{2}:\d{2}:\d{2},\d{3}\s*-->\s*\d{2}:\d{2}:\d{2},\d{3}"#)

        for block in blocks {
            let lines = block.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }

            guard lines.count >= 2 else { continue }

            // Find the timestamp line
            var timestampIndex: Int? = nil
            var timestamp: String? = nil

            for (idx, line) in lines.enumerated() {
                if let regex = timestampRegex,
                   regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    timestampIndex = idx
                    timestamp = line
                    break
                }
            }

            guard let tsIdx = timestampIndex else { continue }

            // Text lines follow the timestamp
            let textLines = lines[(tsIdx + 1)...]
            let text = textLines.joined(separator: " ")
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)

            guard !text.isEmpty else { continue }

            result.append(ParsedLine(
                speaker: nil,
                text: text,
                timestamp: timestamp
            ))
        }

        return result
    }

    // MARK: - Normalize

    /// Combine parsed lines into a single normalized text suitable for LLM input.
    static func normalize(_ lines: [ParsedLine]) -> String {
        lines.map { line in
            if let speaker = line.speaker {
                return "\(speaker): \(line.text)"
            }
            return line.text
        }
        .joined(separator: "\n")
    }
}
