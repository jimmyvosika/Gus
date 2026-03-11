import Foundation
import os

/// Wraps the tree-sitter CLI to extract symbols from source files.
/// Falls back gracefully if tree-sitter is not installed.
final class TreeSitterParser: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "TreeSitterParser")
    private var isAvailable: Bool?

    private static let grammarMap: [String: String] = [
        "Swift": "swift", "TypeScript": "typescript", "JavaScript": "javascript",
        "Python": "python", "Go": "go", "Rust": "rust", "Java": "java",
        "Ruby": "ruby", "C": "c", "C++": "cpp", "C#": "c_sharp",
        "PHP": "php", "Kotlin": "kotlin"
    ]

    /// Check if tree-sitter CLI is installed
    func checkAvailability() async -> Bool {
        if let cached = isAvailable { return cached }
        let result = await runProcess("/usr/bin/which", args: ["tree-sitter"])
        let available = !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        isAvailable = available
        if !available {
            logger.info("tree-sitter CLI not found — AST extraction disabled")
        }
        return available
    }

    /// Parse a single file and extract symbols
    func parseFile(at path: String, language: String) async -> FileSymbols? {
        guard await checkAvailability() else { return nil }
        guard let _ = Self.grammarMap[language] else { return nil }

        let sExpr = await runProcess("/usr/bin/env", args: ["tree-sitter", "parse", path])
        if sExpr.isEmpty { return nil }

        // Read source for identifier extraction (tree-sitter parse doesn't include text)
        guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let sourceLines = source.components(separatedBy: .newlines)

        var symbols = FileSymbols(path: path)
        symbols.functions = extractFunctions(from: sExpr, sourceLines: sourceLines, language: language)
        symbols.classes = extractClasses(from: sExpr, sourceLines: sourceLines, language: language)
        symbols.imports = extractImports(from: sExpr, sourceLines: sourceLines, language: language)

        return symbols
    }

    /// Parse multiple files in batch (caps at 500 files)
    func parseFiles(entries: [(path: String, fullPath: String, language: String)]) async -> [FileSymbols] {
        guard await checkAvailability() else { return [] }

        var results: [FileSymbols] = []
        let capped = entries.prefix(500)

        for entry in capped {
            if let symbols = await parseFile(at: entry.fullPath, language: entry.language) {
                var s = symbols
                s.path = entry.path  // Use relative path
                results.append(s)
            }
        }

        return results
    }

    // MARK: - S-Expression Parsing

    private func extractFunctions(from sExpr: String, sourceLines: [String], language: String) -> [FileSymbols.SymbolInfo] {
        var functions: [FileSymbols.SymbolInfo] = []

        let patterns: [String]
        switch language {
        case "Swift":
            patterns = ["function_declaration", "init_declaration"]
        case "TypeScript", "JavaScript":
            patterns = ["function_declaration", "method_definition", "arrow_function"]
        case "Python":
            patterns = ["function_definition"]
        case "Go":
            patterns = ["function_declaration", "method_declaration"]
        case "Rust":
            patterns = ["function_item"]
        case "Java", "Kotlin", "C#":
            patterns = ["method_declaration", "constructor_declaration"]
        default:
            patterns = ["function_declaration", "function_definition"]
        }

        for pattern in patterns {
            let regex = try? NSRegularExpression(pattern: "\\(\(pattern) \\[(\\d+), \\d+\\]")
            let matches = regex?.matches(in: sExpr, range: NSRange(sExpr.startIndex..., in: sExpr)) ?? []

            for match in matches {
                if let lineRange = Range(match.range(at: 1), in: sExpr),
                   let line = Int(sExpr[lineRange]) {
                    let name = extractIdentifier(after: match.range, in: sExpr, sourceLines: sourceLines) ?? "anonymous"
                    functions.append(FileSymbols.SymbolInfo(name: name, line: line + 1))
                }
            }
        }

        return functions
    }

    private func extractClasses(from sExpr: String, sourceLines: [String], language: String) -> [FileSymbols.SymbolInfo] {
        var classes: [FileSymbols.SymbolInfo] = []

        let patterns: [String]
        switch language {
        case "Swift":
            patterns = ["class_declaration", "struct_declaration", "enum_declaration", "protocol_declaration"]
        case "TypeScript", "JavaScript":
            patterns = ["class_declaration", "interface_declaration"]
        case "Python":
            patterns = ["class_definition"]
        case "Go":
            patterns = ["type_declaration"]
        case "Rust":
            patterns = ["struct_item", "enum_item", "trait_item", "impl_item"]
        case "Java", "Kotlin", "C#":
            patterns = ["class_declaration", "interface_declaration", "enum_declaration"]
        default:
            patterns = ["class_declaration"]
        }

        for pattern in patterns {
            let regex = try? NSRegularExpression(pattern: "\\(\(pattern) \\[(\\d+), \\d+\\]")
            let matches = regex?.matches(in: sExpr, range: NSRange(sExpr.startIndex..., in: sExpr)) ?? []

            for match in matches {
                if let lineRange = Range(match.range(at: 1), in: sExpr),
                   let line = Int(sExpr[lineRange]) {
                    let name = extractIdentifier(after: match.range, in: sExpr, sourceLines: sourceLines) ?? "anonymous"
                    classes.append(FileSymbols.SymbolInfo(name: name, line: line + 1))
                }
            }
        }

        return classes
    }

    private func extractImports(from sExpr: String, sourceLines: [String], language: String) -> [String] {
        var imports: [String] = []

        let pattern: String
        switch language {
        case "Swift": pattern = "import_declaration"
        case "TypeScript", "JavaScript": pattern = "import_statement"
        case "Python": pattern = "import_statement|import_from_statement"
        case "Go": pattern = "import_declaration"
        case "Rust": pattern = "use_declaration"
        default: pattern = "import_declaration|import_statement"
        }

        let regex = try? NSRegularExpression(pattern: "\\((\(pattern)) \\[(\\d+), \\d+\\]")
        let matches = regex?.matches(in: sExpr, range: NSRange(sExpr.startIndex..., in: sExpr)) ?? []

        for match in matches {
            // For imports, extract the whole source line instead of identifier
            if let lineRange = Range(match.range(at: 2), in: sExpr),
               let lineNum = Int(sExpr[lineRange]),
               lineNum < sourceLines.count {
                let importLine = sourceLines[lineNum].trimmingCharacters(in: .whitespaces)
                if !importLine.isEmpty {
                    imports.append(importLine)
                }
            }
        }

        return imports
    }

    /// Extract identifier text by finding the name child node's position in the S-expression,
    /// then reading the actual text from sourceLines at those [row, col] coordinates.
    /// tree-sitter parse format: `name: (simple_identifier [row, colStart] - [row, colEnd])`
    /// Note: Swift uses `simple_identifier`, most other languages use `identifier`.
    private func extractIdentifier(after range: NSRange, in text: String, sourceLines: [String]) -> String? {
        guard let start = Range(range, in: text) else { return nil }
        let remaining = text[start.upperBound...]
        let searchText = String(remaining.prefix(500))

        // Match: name: (simple_identifier [row, colStart] - [row, colEnd])
        // or:    name: (identifier [row, colStart] - [row, colEnd])
        // or:    name: (type_identifier [row, colStart] - [row, colEnd])
        let nameRegex = try? NSRegularExpression(
            pattern: "name: \\((?:simple_)?(?:type_)?identifier \\[(\\d+), (\\d+)\\] - \\[(\\d+), (\\d+)\\]\\)"
        )

        if let nameMatch = nameRegex?.firstMatch(in: searchText, range: NSRange(searchText.startIndex..., in: searchText)),
           let rowRange = Range(nameMatch.range(at: 1), in: searchText),
           let colStartRange = Range(nameMatch.range(at: 2), in: searchText),
           let colEndRange = Range(nameMatch.range(at: 4), in: searchText),
           let row = Int(searchText[rowRange]),
           let colStart = Int(searchText[colStartRange]),
           let colEnd = Int(searchText[colEndRange]),
           row < sourceLines.count {
            let line = sourceLines[row]
            let startIdx = line.index(line.startIndex, offsetBy: min(colStart, line.count))
            let endIdx = line.index(line.startIndex, offsetBy: min(colEnd, line.count))
            if startIdx < endIdx {
                return String(line[startIdx..<endIdx])
            }
        }

        return nil
    }

    // MARK: - Process Helper

    private func runProcess(_ command: String, args: [String]) async -> String {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: command)
            proc.arguments = args

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()

            do {
                try proc.run()
                proc.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
            } catch {
                continuation.resume(returning: "")
            }
        }
    }
}
