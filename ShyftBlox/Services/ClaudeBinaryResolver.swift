import Foundation
import os

/// Resolves the `claude` CLI binary path for use in GUI apps.
/// GUI apps don't inherit shell PATH, so we check common install locations
/// directly (same pattern as WorkbenchManager's tmux detection).
enum ClaudeBinaryResolver {
    private static let logger = Logger(subsystem: "com.shyftblox", category: "ClaudeBinaryResolver")

    /// Common installation paths for the Claude CLI
    private static let commonPaths: [String] = [
        "/opt/homebrew/bin/claude",           // Apple Silicon Homebrew
        "/usr/local/bin/claude",              // Intel Homebrew / npm global
        NSHomeDirectory() + "/.claude/local/claude",  // Claude installer
        NSHomeDirectory() + "/.npm-global/bin/claude", // npm global alt
    ]

    /// Cached resolved path (nil = not yet resolved, empty = not found)
    nonisolated(unsafe) private static var _resolvedPath: String?

    /// Resolve the claude binary path. Returns nil if not found.
    static func resolve() -> String? {
        if let cached = _resolvedPath {
            return cached.isEmpty ? nil : cached
        }

        // Check common paths directly
        if let found = commonPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            logger.info("Found claude CLI at: \(found)")
            _resolvedPath = found
            return found
        }

        // Check Claude Desktop managed path (~/Library/Application Support/Claude/claude-code/<version>/claude)
        if let desktopPath = resolveClaudeDesktopPath() {
            logger.info("Found claude CLI via Claude Desktop: \(desktopPath)")
            _resolvedPath = desktopPath
            return desktopPath
        }

        // Fallback: ask a login shell
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "which claude"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !path.isEmpty && FileManager.default.isExecutableFile(atPath: path) {
                    logger.info("Found claude CLI via login shell: \(path)")
                    _resolvedPath = path
                    return path
                }
            }
        } catch {
            logger.warning("Login shell fallback failed: \(error.localizedDescription)")
        }

        logger.warning("Claude CLI not found")
        _resolvedPath = ""
        return nil
    }

    /// Whether the Claude CLI is available
    static var isAvailable: Bool {
        resolve() != nil
    }

    /// Build a shell command that invokes Claude Code in non-interactive agent mode.
    /// Uses --dangerously-skip-permissions so overnight tasks can write files,
    /// run commands, and push to GitHub without interactive prompts.
    /// - Parameters:
    ///   - prompt: The task prompt for Claude
    ///   - cwd: Working directory (used for context, not for cd)
    /// - Returns: Shell command string suitable for WorkbenchManager.startSession
    static func buildCommand(prompt: String, cwd: String? = nil) -> String? {
        guard let claudePath = resolve() else { return nil }

        // Escape the prompt for shell
        let escaped = prompt
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "'\\''")

        // Use --print with --dangerously-skip-permissions for autonomous overnight execution
        return "'\(claudePath)' --print --dangerously-skip-permissions '\(escaped)'"
    }

    /// Scan Claude Desktop's managed binary directories for the latest version.
    /// Claude Desktop installs the CLI at:
    ///   ~/Library/Application Support/Claude/claude-code/<version>/claude
    ///   ~/Library/Application Support/Claude/claude-code-vm/<version>/claude
    private static func resolveClaudeDesktopPath() -> String? {
        let appSupport = NSHomeDirectory() + "/Library/Application Support/Claude"
        logger.info("Scanning Claude Desktop paths under: \(appSupport)")
        let searchDirs = [
            appSupport + "/claude-code",
            appSupport + "/claude-code-vm",
        ]

        for dir in searchDirs {
            guard let versions = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
                logger.info("Directory not found or unreadable: \(dir)")
                continue
            }
            // Sort version directories descending (latest first)
            let sorted = versions
                .filter { !$0.hasPrefix(".") }
                .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            logger.info("Found \(sorted.count) version(s) in \(dir): \(sorted.joined(separator: ", "))")

            for version in sorted {
                let binaryPath = "\(dir)/\(version)/claude"
                if FileManager.default.isExecutableFile(atPath: binaryPath) {
                    logger.info("Found executable at: \(binaryPath)")
                    return binaryPath
                } else {
                    logger.info("Not executable or missing: \(binaryPath)")
                }
            }
        }
        logger.info("No Claude Desktop binary found")
        return nil
    }

    /// Reset the cached path (useful for testing or after PATH changes)
    static func resetCache() {
        _resolvedPath = nil
    }
}
