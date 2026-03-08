import AppKit
import Foundation

/// Executes per-project launch actions when a block starts.
@MainActor
enum LaunchActionRunner {

    static func execute(actions: [ProjectLaunchAction], projectFolderPath: String = "") {
        for action in actions {
            switch action.type {
            case .url:
                openURL(action.value)
            case .app:
                openApp(action.value)
            case .folder:
                openFolder(action.value, fallback: projectFolderPath)
            case .command:
                runCommand(action.value)
            }
        }
    }

    // MARK: - Handlers

    private static func openURL(_ string: String) {
        var urlString = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlString.isEmpty else { return }
        // Add https:// if no scheme present
        if !urlString.contains("://") {
            urlString = "https://" + urlString
        }
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    private static func openApp(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Try as a full path first (e.g. /Applications/Terminal.app)
        let appURL: URL
        if trimmed.hasPrefix("/") {
            appURL = URL(fileURLWithPath: trimmed)
        } else {
            // Bare name like "Terminal" → /Applications/Terminal.app
            appURL = URL(fileURLWithPath: "/Applications/\(trimmed).app")
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        Task {
            try? await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        }
    }

    private static func openFolder(_ value: String, fallback: String) {
        let path = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePath = path.isEmpty ? fallback : path
        guard !effectivePath.isEmpty else { return }
        let url = URL(fileURLWithPath: effectivePath)
        NSWorkspace.shared.open(url)
    }

    private static func runCommand(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Fire-and-forget shell command
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", trimmed]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
