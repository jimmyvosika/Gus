import Foundation
import SwiftData
import os

/// Manages isolated workbench sessions for agent execution.
/// Supports tmux sessions (preferred) with bare Process() fallback.
/// Uses its own ModelContext from the shared ModelContainer for Swift 6 concurrency safety.
@Observable
final class WorkbenchManager: @unchecked Sendable {

    private let modelContext: ModelContext
    private let processQueue = DispatchQueue(label: "com.shyftblox.workbench", qos: .userInitiated)
    private let logger = Logger(subsystem: "com.shyftblox", category: "WorkbenchManager")

    /// Runtime state (not persisted — keyed by session ID)
    private var activeProcesses: [UUID: ManagedProcess] = [:]

    /// Whether tmux is available on this system
    var tmuxAvailable: Bool = false
    /// Full path to tmux binary (resolved at startup)
    var tmuxPath: String = "/usr/bin/tmux"

    /// Cached active sessions for UI display
    private(set) var activeSessions: [WorkbenchSession] = []

    // MARK: - File System Layout

    private static let workbenchesDir: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".shyftblox")
            .appendingPathComponent("workbenches")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    // MARK: - Init

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        checkTmuxAvailability()
        recoverActiveSessions()
    }

    // MARK: - Internal Types

    private struct ManagedProcess {
        let process: Process
        let stdinPipe: Pipe?
        let stdoutPipe: Pipe?
        let stderrPipe: Pipe?
        let logFileHandle: FileHandle
    }

    // MARK: - tmux Detection

    func checkTmuxAvailability() {
        // Check common install paths directly (GUI apps don't inherit shell PATH)
        let commonPaths = [
            "/opt/homebrew/bin/tmux",   // Apple Silicon Homebrew
            "/usr/local/bin/tmux",      // Intel Homebrew / manual
            "/usr/bin/tmux",            // System
        ]
        if let found = commonPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            tmuxAvailable = true
            tmuxPath = found
            logger.info("tmux found at \(found)")
            return
        }

        // Fallback: ask a login shell (picks up ~/.zprofile PATH)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "which tmux"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0,
               let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !output.isEmpty {
                tmuxAvailable = true
                tmuxPath = output
                logger.info("tmux found via shell at \(output)")
                return
            }
        } catch {}

        tmuxAvailable = false
        logger.info("tmux not found")
    }

    // MARK: - Session Recovery

    /// On app launch, check for orphaned sessions and update their status.
    private func recoverActiveSessions() {
        let descriptor = FetchDescriptor<WorkbenchSession>(
            predicate: #Predicate { $0.statusRaw == "running" || $0.statusRaw == "creating" }
        )
        guard let sessions = try? modelContext.fetch(descriptor) else { return }

        for session in sessions {
            if session.usedTmux {
                // Check if tmux session still exists
                if !isTmuxSessionAlive(session.tmuxSessionName) {
                    session.statusRaw = WorkbenchStatus.failed.rawValue
                    session.stoppedAt = Date()
                    logger.info("Recovered orphaned tmux session: \(session.tmuxSessionName)")
                }
            } else {
                // Bare process sessions can't be recovered after restart
                session.statusRaw = WorkbenchStatus.failed.rawValue
                session.stoppedAt = Date()
                logger.info("Recovered orphaned process session: \(session.id)")
            }
        }
        try? modelContext.save()
        refresh()
    }

    // MARK: - Start Session

    /// Create and start a new workbench session.
    @discardableResult
    func startSession(
        command: String,
        workingDirectory: String = "",
        projectID: UUID? = nil,
        agent: AgentType = .any,
        label: String = ""
    ) -> WorkbenchSession {
        let session = WorkbenchSession()
        session.command = command
        session.workingDirectory = workingDirectory.isEmpty ? FileManager.default.currentDirectoryPath : workingDirectory
        session.projectID = projectID
        session.agentRaw = agent.rawValue
        session.label = label.isEmpty ? String(command.prefix(40)) : label

        // Create session directory
        let sessionDir = Self.workbenchesDir.appendingPathComponent(session.id.uuidString)
        try? FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let logPath = sessionDir.appendingPathComponent("output.log")
        let artifactsDir = sessionDir.appendingPathComponent("artifacts")
        try? FileManager.default.createDirectory(at: artifactsDir, withIntermediateDirectories: true)

        session.logFilePath = logPath.path
        session.artifactsPath = artifactsDir.path

        // Create the log file
        FileManager.default.createFile(atPath: logPath.path, contents: nil)

        modelContext.insert(session)
        try? modelContext.save()

        if tmuxAvailable {
            startWithTmux(session: session)
        } else {
            startWithProcess(session: session)
        }

        refresh()
        NotificationCenter.default.post(name: .workbenchSessionDidChange, object: nil)
        return session
    }

    // MARK: - tmux Backend

    private func startWithTmux(session: WorkbenchSession) {
        let tmuxName = "shyftblox-\(session.id.uuidString.prefix(8))"
        session.tmuxSessionName = tmuxName
        session.usedTmux = true

        // Write the command to a wrapper script to avoid multi-layer shell escaping.
        // The script captures output via tee (not pipe-pane) to avoid race conditions
        // where fast-exiting commands lose output before pipe-pane is set up.
        let sessionDir = Self.workbenchesDir.appendingPathComponent(session.id.uuidString)
        let scriptPath = sessionDir.appendingPathComponent("run.sh").path
        let exitCodePath = sessionDir.appendingPathComponent("exitcode").path
        let escapedLogPath = session.logFilePath.replacingOccurrences(of: "'", with: "'\\''")

        let scriptContent = """
        #!/bin/zsh
        unset CLAUDECODE
        \(session.command) 2>&1 | tee -a '\(escapedLogPath)'
        EXIT_CODE=${pipestatus[1]}
        echo $EXIT_CODE > '\(exitCodePath)'
        exit $EXIT_CODE
        """

        guard FileManager.default.createFile(atPath: scriptPath, contents: scriptContent.data(using: .utf8)) else {
            session.statusRaw = WorkbenchStatus.failed.rawValue
            logger.error("Failed to write run script for tmux session")
            try? modelContext.save()
            return
        }

        // Make the script executable
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)

        // Build tmux command: run the script in a detached session.
        // Output capture is handled by tee in the script — no pipe-pane needed.
        let tmuxCmd = """
        '\(tmuxPath)' new-session -d -s '\(tmuxName)' -c '\(session.workingDirectory)' '\(scriptPath)'
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", tmuxCmd]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()

            if process.terminationStatus == 0 {
                session.statusRaw = WorkbenchStatus.running.rawValue
                session.startedAt = Date()
                logger.info("Started tmux session: \(tmuxName)")

                // Start monitoring
                startTmuxMonitoring(session: session)
            } else {
                session.statusRaw = WorkbenchStatus.failed.rawValue
                logger.error("Failed to start tmux session: \(tmuxName)")
            }
        } catch {
            session.statusRaw = WorkbenchStatus.failed.rawValue
            logger.error("tmux launch error: \(error)")
        }

        try? modelContext.save()
    }

    /// Poll tmux every 5 seconds to check if session is still alive.
    private func startTmuxMonitoring(session: WorkbenchSession) {
        let sessionID = session.id
        let tmuxName = session.tmuxSessionName

        processQueue.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.pollTmuxSession(sessionID: sessionID, tmuxName: tmuxName)
        }
    }

    private func pollTmuxSession(sessionID: UUID, tmuxName: String) {
        guard isTmuxSessionAlive(tmuxName) else {
            // Session ended — read real exit code from the exitcode file written by run.sh
            let exitCodeFile = Self.workbenchesDir
                .appendingPathComponent(sessionID.uuidString)
                .appendingPathComponent("exitcode")
            let exitCodeStr = (try? String(contentsOf: exitCodeFile, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let exitCode = Int(exitCodeStr ?? "") ?? 1 // default to 1 (failure) if file missing

            DispatchQueue.main.async { [weak self] in
                self?.markSessionStopped(id: sessionID, exitCode: exitCode)
            }
            return
        }

        // Update output bytes
        DispatchQueue.main.async { [weak self] in
            self?.updateOutputBytes(id: sessionID)
        }

        // Continue polling
        processQueue.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.pollTmuxSession(sessionID: sessionID, tmuxName: tmuxName)
        }
    }

    private func isTmuxSessionAlive(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tmuxPath)
        process.arguments = ["has-session", "-t", name]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Bare Process Backend

    private func startWithProcess(session: WorkbenchSession) {
        session.usedTmux = false

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", session.command]
        process.currentDirectoryURL = URL(fileURLWithPath: session.workingDirectory)

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = stdinPipe

        // Open log file for writing
        guard let logHandle = FileHandle(forWritingAtPath: session.logFilePath) else {
            session.statusRaw = WorkbenchStatus.failed.rawValue
            try? modelContext.save()
            return
        }

        let sessionID = session.id

        // Capture stdout
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.processQueue.async {
                logHandle.seekToEndOfFile()
                logHandle.write(data)
                DispatchQueue.main.async {
                    self?.updateOutputBytes(id: sessionID)
                }
            }
        }

        // Capture stderr
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.processQueue.async {
                logHandle.seekToEndOfFile()
                logHandle.write(data)
                DispatchQueue.main.async {
                    self?.updateOutputBytes(id: sessionID)
                }
            }
        }

        // Handle process termination
        process.terminationHandler = { [weak self] proc in
            // Clean up pipe handlers
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            logHandle.closeFile()

            DispatchQueue.main.async {
                self?.markSessionStopped(id: sessionID, exitCode: Int(proc.terminationStatus))
                self?.activeProcesses.removeValue(forKey: sessionID)
            }
        }

        do {
            try process.run()
            session.pid = Int(process.processIdentifier)
            session.statusRaw = WorkbenchStatus.running.rawValue
            session.startedAt = Date()

            activeProcesses[sessionID] = ManagedProcess(
                process: process,
                stdinPipe: stdinPipe,
                stdoutPipe: stdoutPipe,
                stderrPipe: stderrPipe,
                logFileHandle: logHandle
            )

            logger.info("Started process session: PID \(process.processIdentifier)")
        } catch {
            session.statusRaw = WorkbenchStatus.failed.rawValue
            logHandle.closeFile()
            logger.error("Process launch error: \(error)")
        }

        try? modelContext.save()
    }

    // MARK: - Stop Session

    func stopSession(id: UUID) {
        guard let session = fetchSession(id: id) else { return }

        if session.usedTmux && !session.tmuxSessionName.isEmpty {
            // Kill tmux session
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmuxPath)
            process.arguments = ["kill-session", "-t", session.tmuxSessionName]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
            logger.info("Killed tmux session: \(session.tmuxSessionName)")
        } else if let managed = activeProcesses[id] {
            // Terminate bare process
            managed.process.terminate()
            // terminationHandler will clean up
        }

        markSessionStopped(id: id, exitCode: 0)
    }

    // MARK: - Send Input

    func sendInput(id: UUID, text: String) {
        guard let session = fetchSession(id: id), session.isActive else { return }

        if session.usedTmux && !session.tmuxSessionName.isEmpty {
            // tmux send-keys
            let escapedText = text.replacingOccurrences(of: "'", with: "'\\''")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmuxPath)
            process.arguments = ["send-keys", "-t", session.tmuxSessionName, escapedText, "Enter"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        } else if let managed = activeProcesses[id] {
            // Write to stdin
            if let data = (text + "\n").data(using: .utf8) {
                managed.stdinPipe?.fileHandleForWriting.write(data)
            }
        }
    }

    // MARK: - Read Log

    /// Read new output from a session's log file starting at the given byte offset.
    /// Returns (newText, newBytePosition).
    func readLog(id: UUID, fromByte: Int = 0) -> (String, Int) {
        guard let session = fetchSession(id: id),
              let handle = FileHandle(forReadingAtPath: session.logFilePath) else {
            return ("", fromByte)
        }
        defer { handle.closeFile() }

        handle.seek(toFileOffset: UInt64(fromByte))
        let data = handle.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        return (text, fromByte + data.count)
    }

    /// Read the full log content for a session.
    func readFullLog(id: UUID) -> String {
        guard let session = fetchSession(id: id),
              let data = try? Data(contentsOf: URL(fileURLWithPath: session.logFilePath)) else {
            return ""
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - Artifacts

    func listArtifacts(id: UUID) -> [URL] {
        guard let session = fetchSession(id: id) else { return [] }
        let artifactsURL = URL(fileURLWithPath: session.artifactsPath)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: artifactsURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return contents
    }

    // MARK: - Cleanup

    func cleanup(id: UUID) {
        guard let session = fetchSession(id: id) else { return }

        // Remove files
        let sessionDir = Self.workbenchesDir.appendingPathComponent(id.uuidString)
        try? FileManager.default.removeItem(at: sessionDir)

        // Remove from SwiftData
        modelContext.delete(session)
        try? modelContext.save()
        refresh()
        NotificationCenter.default.post(name: .workbenchSessionDidChange, object: nil)
    }

    // MARK: - Refresh

    func refresh() {
        let descriptor = FetchDescriptor<WorkbenchSession>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let all = (try? modelContext.fetch(descriptor)) ?? []
        activeSessions = all.filter { $0.isActive }
    }

    /// Fetch all sessions (active + recent)
    func allSessions() -> [WorkbenchSession] {
        let descriptor = FetchDescriptor<WorkbenchSession>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Helpers

    private func fetchSession(id: UUID) -> WorkbenchSession? {
        let descriptor = FetchDescriptor<WorkbenchSession>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func markSessionStopped(id: UUID, exitCode: Int) {
        guard let session = fetchSession(id: id) else { return }
        guard session.isActive else { return }

        session.exitCode = exitCode
        session.stoppedAt = Date()
        session.statusRaw = (exitCode == 0)
            ? WorkbenchStatus.stopped.rawValue
            : WorkbenchStatus.failed.rawValue

        // Update output bytes from log file
        if let attrs = try? FileManager.default.attributesOfItem(atPath: session.logFilePath),
           let size = attrs[.size] as? Int {
            session.outputBytes = size
        }

        try? modelContext.save()
        refresh()
        NotificationCenter.default.post(name: .workbenchSessionDidChange, object: nil)
        logger.info("Session \(id) stopped with exit code \(exitCode)")
    }

    private func updateOutputBytes(id: UUID) {
        guard let session = fetchSession(id: id) else { return }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: session.logFilePath),
           let size = attrs[.size] as? Int {
            session.outputBytes = size
        }
    }
}

// MARK: - Notification Name

extension Notification.Name {
    static let workbenchSessionDidChange = Notification.Name("WorkbenchSessionDidChange")
}
