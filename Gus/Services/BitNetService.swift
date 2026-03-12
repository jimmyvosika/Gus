import Foundation
import os

@Observable
final class BitNetService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "BitNetService")
    private let lock = NSLock()

    // MARK: - Types

    enum InstallStage: String, Sendable {
        case clone = "Cloning BitNet repository"
        case conda = "Creating conda environment"
        case pip = "Installing Python dependencies"
        case build = "Building inference engine"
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
        async let cmakeCheck = runCommand("cmake", arguments: ["--version"])
        async let clangCheck = runCommand("clang", arguments: ["--version"])
        async let condaCheck = runCommand("conda", arguments: ["--version"])

        let (git, cmake, clang, conda) = await (gitCheck, cmakeCheck, clangCheck, condaCheck)

        return [
            PrerequisiteResult(
                name: "git", installed: git.exitCode == 0,
                version: git.output.components(separatedBy: " ").last?.trimmingCharacters(in: .whitespacesAndNewlines),
                installHint: "xcode-select --install"
            ),
            PrerequisiteResult(
                name: "CMake", installed: cmake.exitCode == 0,
                version: cmake.output.components(separatedBy: "\n").first?.components(separatedBy: " ").last,
                installHint: "brew install cmake"
            ),
            PrerequisiteResult(
                name: "Clang", installed: clang.exitCode == 0,
                version: nil,
                installHint: "xcode-select --install"
            ),
            PrerequisiteResult(
                name: "conda", installed: conda.exitCode == 0,
                version: conda.output.trimmingCharacters(in: .whitespacesAndNewlines),
                installHint: "brew install miniforge"
            ),
        ]
    }

    // MARK: - Install

    func install() async throws {
        let prereqs = await checkPrerequisites()
        let missing = prereqs.filter { !$0.installed }
        if let first = missing.first {
            throw BitNetError.prerequisiteMissing("\(first.name). Install via: \(first.installHint)")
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

        // Stage 4: Build
        installState = .installing(stage: .build, progress: 0.0)
        logger.info("Building BitNet inference engine...")
        let buildResult = await runCommand("conda", arguments: [
            "run", "-n", condaEnvName, "python", "setup_env.py",
            "-md", "models/BitNet-b1.58-2B-4T", "-q", "i2_s"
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

    // MARK: - Private Helpers

    private func runCommand(_ command: String, arguments: [String] = [], workingDirectory: URL? = nil, environment: [String: String]? = nil) async -> (output: String, exitCode: Int32) {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = [command] + arguments
            if let wd = workingDirectory {
                proc.currentDirectoryURL = wd
            }
            if let env = environment {
                var combined = ProcessInfo.processInfo.environment
                for (k, v) in env { combined[k] = v }
                proc.environment = combined
            }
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
