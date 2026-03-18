import Foundation
import os

@Observable
final class BitNetService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "BitNetService")

    // MARK: - Types

    enum InstallStage: Sendable {
        case prerequisites
        case clone
        case conda
        case pip
        case build

        var label: String {
            switch self {
            case .prerequisites: return "Installing prerequisites"
            case .clone: return "Cloning BitNet repository"
            case .conda: return "Creating conda environment"
            case .pip: return "Installing Python dependencies"
            case .build: return "Downloading model & building engine"
            }
        }

        /// Step number (1-based) out of total steps
        var step: Int {
            switch self {
            case .prerequisites: return 1
            case .clone: return 2
            case .conda: return 3
            case .pip: return 4
            case .build: return 5
            }
        }

        static let totalSteps = 5
    }

    enum InstallState: Sendable {
        case notInstalled
        case installing(stage: InstallStage, progress: Double)
        case installed
        case failed(String)
    }

    enum BitNetError: LocalizedError {
        case notInstalled
        case prerequisiteMissing(String)
        case installFailed(String)
        case downloadFailed(String)
        case inferenceFailed(String)
        case timeout

        var errorDescription: String? {
            switch self {
            case .notInstalled: return "BitNet is not installed"
            case .prerequisiteMissing(let dep): return "Missing prerequisite: \(dep)"
            case .installFailed(let msg): return "Installation failed: \(msg)"
            case .downloadFailed(let msg): return "Model download failed: \(msg)"
            case .inferenceFailed(let msg): return "Inference failed: \(msg)"
            case .timeout: return "Inference timed out"
            }
        }
    }

    struct GenerateResponse: Sendable {
        let response: String
        let promptEvalCount: Int
        let evalCount: Int
        let totalDuration: Int64 // nanoseconds
    }

    // MARK: - State

    private(set) var installState: InstallState = .notInstalled
    private(set) var installedModels: [InstalledBitNetModel] = []

    // MARK: - Paths

    private var bitnetDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Gus/bitnet")
    }

    private var repoDir: URL {
        bitnetDir.appendingPathComponent("BitNet")
    }

    private var modelsDir: URL {
        repoDir.appendingPathComponent("models")
    }

    private let condaEnvName = "gus-bitnet"
    private let inferenceTimeout: TimeInterval = 300

    // MARK: - Init

    init() {
        checkInstallState()
    }

    // MARK: - State Checking

    func checkInstallState() {
        let fm = FileManager.default
        let repoExists = fm.fileExists(atPath: repoDir.path)
        let binaryPath = repoDir.appendingPathComponent("build/bin/llama-cli").path
        let binaryExists = fm.fileExists(atPath: binaryPath)

        if repoExists && binaryExists {
            installState = .installed
            scanInstalledModels()
        } else if case .installing = installState {
            // Don't override active installation
        } else {
            installState = .notInstalled
        }
    }

    private func scanInstalledModels() {
        let fm = FileManager.default
        var models: [InstalledBitNetModel] = []

        for entry in BitNetCatalogEntry.catalog {
            let dirName = entry.id.components(separatedBy: "/").last?
                .replacingOccurrences(of: "-gguf", with: "") ?? entry.id
            let modelDir = modelsDir.appendingPathComponent(dirName)

            guard fm.fileExists(atPath: modelDir.path),
                  let contents = try? fm.contentsOfDirectory(atPath: modelDir.path),
                  let ggufFile = contents.first(where: { $0.hasSuffix(".gguf") }) else {
                continue
            }

            let ggufPath = modelDir.appendingPathComponent(ggufFile).path
            let size = (try? fm.attributesOfItem(atPath: ggufPath)[.size] as? Int64) ?? 0

            models.append(InstalledBitNetModel(
                id: entry.id,
                name: entry.name,
                path: ggufPath,
                sizeBytes: size
            ))
        }

        installedModels = models
    }

    // MARK: - Prerequisites

    struct PrerequisiteResult: Sendable {
        let name: String
        let installed: Bool
        let version: String?
        let installHint: String
    }

    func checkPrerequisites() async -> [PrerequisiteResult] {
        async let gitCheck = runCommand("git", arguments: ["--version"])
        async let cmakeCheck = findTool("cmake", versionArgs: ["--version"])
        async let clangCheck = runCommand("clang", arguments: ["--version"])
        async let condaCheck = findTool("conda", versionArgs: ["--version"])

        let (git, cmake, clang, conda) = await (gitCheck, cmakeCheck, clangCheck, condaCheck)

        return [
            PrerequisiteResult(
                name: "git", installed: git.exitCode == 0,
                version: git.output.components(separatedBy: " ").last?.trimmingCharacters(in: .whitespacesAndNewlines),
                installHint: "xcode-select --install"
            ),
            PrerequisiteResult(
                name: "CMake", installed: cmake.found,
                version: cmake.version,
                installHint: "brew install cmake"
            ),
            PrerequisiteResult(
                name: "Clang", installed: clang.exitCode == 0,
                version: nil,
                installHint: "xcode-select --install"
            ),
            PrerequisiteResult(
                name: "conda", installed: conda.found,
                version: conda.version,
                installHint: "brew install miniforge"
            ),
        ]
    }

    /// Check for a tool on PATH first, then try well-known absolute paths.
    /// Handles brew tools that sometimes don't get symlinked to /opt/homebrew/bin.
    private func findTool(_ name: String, versionArgs: [String]) async -> (found: Bool, version: String?) {
        // Try via PATH (enriched environment)
        let pathCheck = await runCommand(name, arguments: versionArgs)
        if pathCheck.exitCode == 0 {
            let ver = pathCheck.output.components(separatedBy: "\n").first?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (true, ver)
        }

        // Fallback: check well-known locations (brew Cellar, Caskroom, etc.)
        let knownPaths: [String]
        switch name {
        case "cmake":
            knownPaths = [
                "/opt/homebrew/bin/cmake",
                "/usr/local/bin/cmake",
            ]
            // Also glob the Cellar in case it's installed but not linked
            let cellarGlob = "/opt/homebrew/Cellar/cmake"
            if FileManager.default.fileExists(atPath: cellarGlob) {
                return (true, nil)
            }
        case "conda":
            knownPaths = [
                "/opt/homebrew/bin/conda",
                "/opt/homebrew/Caskroom/miniforge/base/bin/conda",
                "/opt/homebrew/Caskroom/miniforge/base/condabin/conda",
                "\(NSHomeDirectory())/miniforge3/bin/conda",
                "\(NSHomeDirectory())/miniconda3/bin/conda",
                "/usr/local/bin/conda",
            ]
        default:
            knownPaths = []
        }

        for path in knownPaths {
            if FileManager.default.fileExists(atPath: path) {
                let check = await runCommand(path, arguments: versionArgs)
                let ver = check.output.components(separatedBy: "\n").first?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return (true, ver)
            }
        }

        return (false, nil)
    }

    // MARK: - Install

    func install() async throws {
        let prereqs = await checkPrerequisites()
        let missing = prereqs.filter { !$0.installed }

        if !missing.isEmpty {
            try await installPrerequisites(missing)

            // Re-check after installation
            let recheck = await checkPrerequisites()
            let stillMissing = recheck.filter { !$0.installed }
            if let first = stillMissing.first {
                let msg = "\(first.name) could not be installed automatically. Install manually via: \(first.installHint)"
                installState = .failed(msg)
                throw BitNetError.prerequisiteMissing(msg)
            }
        }

        let fm = FileManager.default
        try? fm.createDirectory(at: bitnetDir, withIntermediateDirectories: true)

        // Stage 1: Clone
        installState = .installing(stage: .clone, progress: 0.0)
        logger.info("Cloning BitNet repository...")
        let cloneResult = await runCommand("git", arguments: [
            "clone", "--recursive", "https://github.com/microsoft/BitNet.git"
        ], workingDirectory: bitnetDir)
        guard cloneResult.exitCode == 0 else {
            let msg = "Git clone failed: \(cloneResult.output)"
            installState = .failed(msg)
            throw BitNetError.installFailed(msg)
        }
        installState = .installing(stage: .clone, progress: 1.0)

        // Stage 2: Create conda environment
        installState = .installing(stage: .conda, progress: 0.0)
        logger.info("Creating conda environment...")
        let condaResult = await runCommand("conda", arguments: [
            "create", "-n", condaEnvName, "python=3.9", "-y"
        ])
        guard condaResult.exitCode == 0 else {
            let msg = "Conda env creation failed: \(condaResult.output)"
            installState = .failed(msg)
            throw BitNetError.installFailed(msg)
        }
        installState = .installing(stage: .conda, progress: 1.0)

        // Stage 3: Install Python dependencies
        installState = .installing(stage: .pip, progress: 0.0)
        logger.info("Installing Python dependencies...")
        let pipResult = await runCommand("conda", arguments: [
            "run", "-n", condaEnvName, "pip", "install", "-r", "requirements.txt"
        ], workingDirectory: repoDir)
        guard pipResult.exitCode == 0 else {
            let msg = "pip install failed: \(pipResult.output)"
            installState = .failed(msg)
            throw BitNetError.installFailed(msg)
        }
        installState = .installing(stage: .pip, progress: 1.0)

        // Stage 4: Download model & build
        installState = .installing(stage: .build, progress: 0.0)
        logger.info("Downloading model and building BitNet inference engine...")
        let buildResult = await runCommand("conda", arguments: [
            "run", "-n", condaEnvName, "python", "setup_env.py",
            "--hf-repo", "microsoft/BitNet-b1.58-2B-4T-gguf", "-q", "i2_s"
        ], workingDirectory: repoDir)
        guard buildResult.exitCode == 0 else {
            let msg = "Build failed: \(String(buildResult.output.suffix(500)))"
            installState = .failed(msg)
            throw BitNetError.installFailed(msg)
        }
        installState = .installing(stage: .build, progress: 1.0)

        installState = .installed
        scanInstalledModels()
        logger.info("BitNet installation complete")
    }

    // MARK: - Prerequisite Auto-Install (via Terminal)

    /// Builds a shell script that installs all missing prerequisites,
    /// opens Terminal.app to run it, then polls until everything is available.
    private func installPrerequisites(_ missing: [PrerequisiteResult]) async throws {
        installState = .installing(stage: .prerequisites, progress: 0.0)
        logger.info("Missing prerequisites: \(missing.map(\.name).joined(separator: ", "))")

        // Build a single install script for all missing tools
        var scriptLines: [String] = [
            "echo '🔧 GUS — Installing BitNet prerequisites...'",
            "echo ''",
            "set -e",  // Stop on first error
        ]

        let needsXcodeCLT = missing.contains { $0.name == "git" || $0.name == "Clang" }
        let needsBrew = missing.contains { $0.name == "CMake" || $0.name == "conda" }
        let needsCMake = missing.contains { $0.name == "CMake" }
        let needsConda = missing.contains { $0.name == "conda" }

        // Ensure Xcode CLI Tools
        if needsXcodeCLT {
            scriptLines += [
                "echo '→ Installing Xcode Command Line Tools...'",
                "xcode-select --install 2>/dev/null || true",
                "echo '  Waiting for Xcode CLT installer to complete...'",
                "until xcode-select -p &>/dev/null; do sleep 5; done",
                "echo '  ✓ Xcode Command Line Tools installed'",
                "echo ''",
            ]
        }

        // Ensure Homebrew (needed for cmake and miniforge)
        if needsBrew {
            scriptLines += [
                "if ! command -v brew &>/dev/null; then",
                "  echo '→ Installing Homebrew...'",
                "  /bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"",
                "  eval \"$(/opt/homebrew/bin/brew shellenv 2>/dev/null || /usr/local/bin/brew shellenv 2>/dev/null)\"",
                "  echo '  ✓ Homebrew installed'",
                "  echo ''",
                "fi",
            ]
        }

        if needsCMake {
            scriptLines += [
                "echo '→ Installing CMake...'",
                "brew install cmake",
                "brew link cmake 2>/dev/null || true",
                "echo '  ✓ CMake installed'",
                "echo ''",
            ]
        }

        if needsConda {
            scriptLines += [
                "echo '→ Installing Miniforge (conda)...'",
                "brew install miniforge",
                "brew link miniforge 2>/dev/null || true",
                "conda init \"$(basename \"$SHELL\")\" 2>/dev/null || true",
                "echo '  ✓ Miniforge installed'",
                "echo ''",
            ]
        }

        scriptLines += [
            "echo '✅ All prerequisites installed! Return to GUS and click Install BitNet.'",
            "echo ''",
        ]

        let fullScript = scriptLines.joined(separator: "\n")

        // Write script to temp file so Terminal can source it cleanly
        let tempScript = FileManager.default.temporaryDirectory
            .appendingPathComponent("gus-install-prereqs-\(UUID().uuidString).sh")
        try fullScript.write(to: tempScript, atomically: true, encoding: .utf8)

        // Open Terminal.app and run the script
        let appleScript = """
        tell application "Terminal"
            activate
            do script "/bin/bash '\(tempScript.path)'"
        end tell
        """
        logger.info("Opening Terminal to install prerequisites...")
        let openResult = await runCommand("osascript", arguments: ["-e", appleScript])
        if openResult.exitCode != 0 {
            logger.warning("osascript failed: \(openResult.output)")
            // Try fallback: open Terminal directly
            _ = await runCommand("open", arguments: ["-a", "Terminal", tempScript.path])
        }

        // Poll until all missing tools become available (timeout 15 min)
        let deadline = Date().addingTimeInterval(900)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 5_000_000_000) // 5 seconds

            let recheck = await checkPrerequisites()
            let stillMissing = recheck.filter { !$0.installed }

            let progress = 1.0 - (Double(stillMissing.count) / Double(missing.count))
            installState = .installing(stage: .prerequisites, progress: max(0.1, progress))

            if stillMissing.isEmpty {
                logger.info("All prerequisites now available")
                try? FileManager.default.removeItem(at: tempScript)
                return
            }
        }

        try? FileManager.default.removeItem(at: tempScript)
        throw BitNetError.installFailed("Prerequisite installation timed out. Complete the install in Terminal, then retry.")
    }

    func uninstall() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: repoDir.path) {
            try fm.removeItem(at: repoDir)
        }
        Task {
            _ = await runCommand("conda", arguments: ["env", "remove", "-n", condaEnvName, "-y"])
        }
        installState = .notInstalled
        installedModels = []
    }

    // MARK: - Model Management

    func pull(modelID: String, onProgress: @escaping @Sendable (Double, String) -> Void) async throws {
        guard case .installed = installState else {
            throw BitNetError.notInstalled
        }

        guard let catalogEntry = BitNetCatalogEntry.catalog.first(where: { $0.id == modelID }) else {
            throw BitNetError.downloadFailed("Unknown model: \(modelID)")
        }
        _ = catalogEntry // validate exists; we derive dirName from modelID

        let dirName = modelID.components(separatedBy: "/").last?
            .replacingOccurrences(of: "-gguf", with: "") ?? modelID

        onProgress(0.0, "Starting download...")
        logger.info("Downloading BitNet model: \(modelID)")

        // huggingface-cli download writes progress to stderr
        let result = await runCommand("conda", arguments: [
            "run", "-n", condaEnvName,
            "huggingface-cli", "download", modelID,
            "--local-dir", modelsDir.appendingPathComponent(dirName).path
        ])

        if result.exitCode != 0 {
            let msg = "Download failed: \(String(result.output.suffix(300)))"
            throw BitNetError.downloadFailed(msg)
        }

        onProgress(1.0, "Complete")
        logger.info("Downloaded model: \(modelID)")
        scanInstalledModels()
    }

    func delete(modelID: String) throws {
        let dirName = modelID.components(separatedBy: "/").last?
            .replacingOccurrences(of: "-gguf", with: "") ?? modelID
        let modelDir = modelsDir.appendingPathComponent(dirName)

        let fm = FileManager.default
        if fm.fileExists(atPath: modelDir.path) {
            try fm.removeItem(at: modelDir)
        }

        logger.info("Deleted model: \(modelID)")
        scanInstalledModels()
    }

    func isModelInstalled(_ modelID: String) -> Bool {
        installedModels.contains { $0.id == modelID }
    }

    // MARK: - Inference

    func generate(model: String, prompt: String, system: String? = nil) async throws -> GenerateResponse {
        guard case .installed = installState else {
            throw BitNetError.notInstalled
        }

        guard let installedModel = installedModels.first(where: {
            $0.id == model || $0.path.contains(model)
        }) else {
            throw BitNetError.inferenceFailed("Model not found: \(model)")
        }

        // Write prompt to temp file to avoid shell injection
        let tempDir = FileManager.default.temporaryDirectory
        let promptFile = tempDir.appendingPathComponent("gus-bitnet-prompt-\(UUID().uuidString).txt")
        let fullPrompt: String
        if let system {
            fullPrompt = "System: \(system)\n\nUser: \(prompt)"
        } else {
            fullPrompt = prompt
        }
        try fullPrompt.write(to: promptFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: promptFile) }

        let startTime = Date()

        // Run inference with timeout
        let result = await runCommandWithTimeout(
            "conda", arguments: [
                "run", "-n", condaEnvName,
                "python", "run_inference.py",
                "-m", installedModel.path,
                "-f", promptFile.path,
                "-t", "0.7"
            ],
            workingDirectory: repoDir,
            timeout: inferenceTimeout
        )

        let duration = Date().timeIntervalSince(startTime)

        guard result.exitCode == 0 else {
            if result.timedOut {
                throw BitNetError.timeout
            }
            throw BitNetError.inferenceFailed(String(result.output.suffix(300)))
        }

        // Parse output — BitNet prints the generated text to stdout
        // Strip any prompt echo and metadata lines
        let responseText = parseInferenceOutput(result.output)

        return GenerateResponse(
            response: responseText,
            promptEvalCount: 0, // BitNet doesn't report these in the same format
            evalCount: estimateTokenCount(responseText),
            totalDuration: Int64(duration * 1_000_000_000)
        )
    }

    // MARK: - Private Helpers

    private func parseInferenceOutput(_ output: String) -> String {
        // BitNet's run_inference.py outputs the generated text
        // Filter out metadata/logging lines
        let lines = output.components(separatedBy: "\n")
        let filtered = lines.filter { line in
            !line.hasPrefix("llama_") &&
            !line.hasPrefix("main:") &&
            !line.hasPrefix("system_info:") &&
            !line.hasPrefix("sampling:") &&
            !line.hasPrefix("generate:") &&
            !line.isEmpty
        }
        return filtered.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func estimateTokenCount(_ text: String) -> Int {
        // Rough estimate: ~4 chars per token for English
        max(1, text.count / 4)
    }

    /// Build a process environment with common tool paths (Homebrew, conda, etc.)
    /// GUI apps don't source .zshrc/.zprofile, so tools installed via Homebrew
    /// or conda won't be on the default PATH.
    private func enrichedEnvironment(merging extra: [String: String]? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let currentPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"

        // Common tool paths that GUI apps miss
        let additionalPaths = [
            "/opt/homebrew/bin",           // Homebrew (Apple Silicon)
            "/opt/homebrew/sbin",
            "/usr/local/bin",              // Homebrew (Intel) + other user tools
            "/usr/local/sbin",
            "\(NSHomeDirectory())/miniforge3/condabin",   // conda via miniforge
            "\(NSHomeDirectory())/miniconda3/condabin",   // conda via miniconda
            "\(NSHomeDirectory())/anaconda3/condabin",    // conda via anaconda
            "/opt/homebrew/Caskroom/miniforge/base/condabin",
        ]

        let missingPaths = additionalPaths.filter { !currentPath.contains($0) }
        if !missingPaths.isEmpty {
            env["PATH"] = (missingPaths + [currentPath]).joined(separator: ":")
        }

        if let extra {
            for (k, v) in extra { env[k] = v }
        }

        return env
    }

    private struct CommandResult: Sendable {
        let output: String
        let exitCode: Int32
        let timedOut: Bool
    }

    /// Thread-safe coordinator for timeout vs. termination in `runCommandWithTimeout`.
    private final class TimeoutProcessRunner: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        private var timeoutWork: DispatchWorkItem?

        /// Returns `true` exactly once; all subsequent calls return `false`.
        func tryResume() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if resumed { return false }
            resumed = true
            return true
        }

        func cancelTimeout() {
            lock.lock()
            let work = timeoutWork
            lock.unlock()
            work?.cancel()
        }

        func setTimeoutWork(_ work: DispatchWorkItem) {
            lock.lock()
            timeoutWork = work
            lock.unlock()
        }
    }

    private func runCommandWithTimeout(
        _ command: String,
        arguments: [String] = [],
        workingDirectory: URL? = nil,
        timeout: TimeInterval
    ) async -> CommandResult {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = [command] + arguments
            if let wd = workingDirectory {
                proc.currentDirectoryURL = wd
            }
            proc.environment = enrichedEnvironment()
            let pipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = errPipe

            let runner = TimeoutProcessRunner()

            // Timeout watchdog
            let timeoutWork = DispatchWorkItem {
                guard runner.tryResume() else { return }
                proc.terminate()
                let outData = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outData, encoding: .utf8) ?? ""
                continuation.resume(returning: CommandResult(output: output, exitCode: -1, timedOut: true))
            }
            runner.setTimeoutWork(timeoutWork)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

            proc.terminationHandler = { _ in
                runner.cancelTimeout()
                guard runner.tryResume() else { return }
                let outData = pipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outData, encoding: .utf8) ?? ""
                let errOutput = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: CommandResult(
                    output: output + errOutput, exitCode: proc.terminationStatus, timedOut: false
                ))
            }
            do {
                try proc.run()
            } catch {
                runner.cancelTimeout()
                guard runner.tryResume() else { return }
                continuation.resume(returning: CommandResult(
                    output: error.localizedDescription, exitCode: -1, timedOut: false
                ))
            }
        }
    }

    private func runCommand(_ command: String, arguments: [String] = [], workingDirectory: URL? = nil, environment: [String: String]? = nil) async -> (output: String, exitCode: Int32) {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = [command] + arguments
            if let wd = workingDirectory {
                proc.currentDirectoryURL = wd
            }
            proc.environment = enrichedEnvironment(merging: environment)
            let pipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = errPipe
            proc.terminationHandler = { _ in
                let outData = pipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outData, encoding: .utf8) ?? ""
                let errOutput = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: (output: output + errOutput, exitCode: proc.terminationStatus))
            }
            do {
                try proc.run()
            } catch {
                continuation.resume(returning: (output: error.localizedDescription, exitCode: -1))
            }
        }
    }
}
