import Foundation
import os

final class BrowserAutomationService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "BrowserAutomation")
    let credentialVault: CredentialVault
    private let processTimeout: TimeInterval = 300 // 5 minutes

    init(credentialVault: CredentialVault) {
        self.credentialVault = credentialVault
    }

    // MARK: - Availability

    private let lock = NSLock()
    private var _nodeAvailable: Bool?

    /// Check if Node.js is available on the system
    func isNodeAvailable() -> Bool {
        lock.lock()
        let cached = _nodeAvailable
        lock.unlock()
        if let cached { return cached }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["node", "--version"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let available: Bool
        do {
            try proc.run()
            proc.waitUntilExit()
            available = proc.terminationStatus == 0
        } catch {
            available = false
        }
        lock.lock()
        _nodeAvailable = available
        lock.unlock()
        return available
    }

    /// Check if Playwright is installed
    func isPlaywrightAvailable() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["node", "-e", "require('playwright')"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Execute a web task
    func execute(task: WebTask) async -> WebTaskResult {
        let startTime = Date()
        logger.info("Starting web task: \(task.name)")

        var result = WebTaskResult(success: false)

        // Check Node.js + Playwright availability
        guard isNodeAvailable() else {
            result.errorMessage = "Node.js is not installed. Install it via: brew install node"
            return result
        }
        guard isPlaywrightAvailable() else {
            result.errorMessage = "Playwright is not installed. Install it via: npm install -g playwright"
            return result
        }

        // Retrieve credentials if needed
        var username: String?
        var password: String?
        if !task.credentialService.isEmpty {
            do {
                if let cred = try credentialVault.retrieve(service: task.credentialService) {
                    username = cred.account
                    password = cred.password
                } else {
                    result.errorMessage = "No credentials found for service: \(task.credentialService)"
                    return result
                }
            } catch {
                result.errorMessage = "Failed to retrieve credentials: \(error.localizedDescription)"
                return result
            }
        }

        // Build Playwright script (credentials passed via env vars, not in script)
        let script = buildPlaywrightScript(
            steps: task.steps,
            hasCredentials: username != nil,
            downloadPath: task.downloadPath,
            screenshotOnFailure: task.screenshotOnFailure
        )

        // Build environment for credential passing
        var env: [String: String] = [:]
        if let username { env["GUS_CRED_USER"] = username }
        if let password { env["GUS_CRED_PASS"] = password }

        // Execute via Node.js + Playwright
        var retries = 0
        while retries <= task.maxRetries {
            let output = await executeScript(script, downloadPath: task.downloadPath, environment: env)

            if output.success {
                result.success = true
                result.downloadedFiles = output.downloadedFiles
                result.extractedData = output.extractedData
                result.screenshotPaths = output.screenshotPaths
                break
            } else {
                retries += 1
                if retries > task.maxRetries {
                    result.errorMessage = output.errorMessage ?? "Task failed after \(task.maxRetries + 1) attempts"
                    if let err = output.errorMessage, err.contains("login") || err.contains("auth") || err.contains("password") {
                        result.errorMessage = "Authentication failed — credential may be expired"
                    }
                }
            }
        }

        result.duration = Date().timeIntervalSince(startTime)
        logger.info("Web task '\(task.name)' completed: \(result.success ? "success" : "failed") in \(String(format: "%.1f", result.duration))s")

        return result
    }

    // MARK: - Script Generation

    private func buildPlaywrightScript(
        steps: [WebTaskStep],
        hasCredentials: Bool,
        downloadPath: String,
        screenshotOnFailure: Bool
    ) -> String {
        var lines: [String] = []
        lines.append("const { chromium } = require('playwright');")
        lines.append("")
        lines.append("(async () => {")

        // Read credentials from environment variables (never written to disk)
        if hasCredentials {
            lines.append("  const GUS_USER = process.env.GUS_CRED_USER || '';")
            lines.append("  const GUS_PASS = process.env.GUS_CRED_PASS || '';")
        }

        lines.append("  const browser = await chromium.launch({ headless: true });")
        lines.append("  const context = await browser.newContext({")
        lines.append("    acceptDownloads: true,")
        lines.append("  });")
        lines.append("  const page = await context.newPage();")
        lines.append("  const results = { downloads: [], extracted: {}, screenshots: [] };")
        lines.append("")
        lines.append("  try {")

        for (index, step) in steps.enumerated() {
            switch step.type {
            case .navigate:
                lines.append("    await page.goto('\(escapeJS(step.value))');")
            case .fillUsername:
                lines.append("    await page.fill('\(escapeJS(step.selector))', GUS_USER);")
            case .fillPassword:
                lines.append("    await page.fill('\(escapeJS(step.selector))', GUS_PASS);")
            case .click:
                lines.append("    await page.click('\(escapeJS(step.selector))');")
            case .waitForSelector:
                lines.append("    await page.waitForSelector('\(escapeJS(step.selector))', { timeout: \(step.timeoutSeconds * 1000) });")
            case .waitForText:
                lines.append("    await page.waitForFunction(() => document.body.innerText.includes('\(escapeJS(step.value))'), { timeout: \(step.timeoutSeconds * 1000) });")
            case .waitSeconds:
                lines.append("    await page.waitForTimeout(\(step.timeoutSeconds * 1000));")
            case .download:
                lines.append("    const [download_\(index)] = await Promise.all([")
                lines.append("      page.waitForEvent('download'),")
                lines.append("      page.click('\(escapeJS(step.selector))')")
                lines.append("    ]);")
                let savePath = downloadPath.isEmpty ? "/tmp" : downloadPath
                lines.append("    const dlPath_\(index) = '\(escapeJS(savePath))/' + download_\(index).suggestedFilename();")
                lines.append("    await download_\(index).saveAs(dlPath_\(index));")
                lines.append("    results.downloads.push(dlPath_\(index));")
            case .screenshot:
                // Use index-based filename for unique concurrent-safe paths
                let screenshotPath = "/tmp/gus-screenshot-\(UUID().uuidString).png"
                lines.append("    await page.screenshot({ path: '\(escapeJS(screenshotPath))' });")
                lines.append("    results.screenshots.push('\(escapeJS(screenshotPath))');")
            case .extractText:
                // Use index-based variable name to avoid JS syntax errors from user labels
                lines.append("    const extracted_\(index) = await page.textContent('\(escapeJS(step.selector))');")
                lines.append("    results.extracted['\(escapeJS(step.label))'] = extracted_\(index);")
            }
        }

        lines.append("    console.log('GUS_RESULT:' + JSON.stringify(results));")
        lines.append("  } catch (error) {")
        if screenshotOnFailure {
            let failurePath = "/tmp/gus-failure-\(UUID().uuidString).png"
            lines.append("    await page.screenshot({ path: '\(escapeJS(failurePath))' }).catch(() => {});")
            lines.append("    results.screenshots.push('\(escapeJS(failurePath))');")
        }
        lines.append("    console.error('GUS_ERROR:' + error.message);")
        lines.append("  } finally {")
        lines.append("    await browser.close();")
        lines.append("  }")
        lines.append("})();")

        return lines.joined(separator: "\n")
    }

    private func escapeJS(_ str: String) -> String {
        str.replacingOccurrences(of: "\\", with: "\\\\")   // backslash first
           .replacingOccurrences(of: "'", with: "\\'")
           .replacingOccurrences(of: "\n", with: "\\n")
           .replacingOccurrences(of: "\r", with: "\\r")
           .replacingOccurrences(of: "\0", with: "")        // strip null bytes
    }

    // MARK: - Script Execution

    private struct ScriptOutput {
        var success: Bool
        var downloadedFiles: [String] = []
        var extractedData: [String: String] = [:]
        var screenshotPaths: [String] = []
        var errorMessage: String?
    }

    private func executeScript(_ script: String, downloadPath: String, environment: [String: String] = [:]) async -> ScriptOutput {
        if !downloadPath.isEmpty {
            try? FileManager.default.createDirectory(atPath: downloadPath, withIntermediateDirectories: true)
        }

        let tempScript = FileManager.default.temporaryDirectory.appendingPathComponent("gus-webtask-\(UUID().uuidString).js")
        try? script.write(to: tempScript, atomically: true, encoding: .utf8)

        defer { try? FileManager.default.removeItem(at: tempScript) }

        return await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = ["node", tempScript.path]

            // Pass credentials via environment (never written to disk)
            var env = ProcessInfo.processInfo.environment
            for (key, value) in environment {
                env[key] = value
            }
            proc.environment = env

            let stdout = Pipe()
            let stderr = Pipe()
            proc.standardOutput = stdout
            proc.standardError = stderr

            do {
                try proc.run()

                // Enforce process timeout to prevent indefinite hangs
                let timeoutItem = DispatchWorkItem {
                    if proc.isRunning {
                        proc.terminate()
                    }
                }
                DispatchQueue.global().asyncAfter(
                    deadline: .now() + self.processTimeout,
                    execute: timeoutItem
                )

                proc.waitUntilExit()
                timeoutItem.cancel()

                let outData = stdout.fileHandleForReading.readDataToEndOfFile()
                let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                let outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = String(data: errData, encoding: .utf8) ?? ""

                var output = ScriptOutput(success: false)

                // Check for timeout (SIGTERM = 15)
                if proc.terminationStatus == 15 || proc.terminationReason == .uncaughtSignal {
                    output.errorMessage = "Task timed out after \(Int(self.processTimeout))s"
                    continuation.resume(returning: output)
                    return
                }

                if let resultLine = outStr.components(separatedBy: .newlines).first(where: { $0.hasPrefix("GUS_RESULT:") }) {
                    let jsonStr = String(resultLine.dropFirst("GUS_RESULT:".count))
                    if let data = jsonStr.data(using: .utf8),
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        output.success = true
                        output.downloadedFiles = (json["downloads"] as? [String]) ?? []
                        output.extractedData = (json["extracted"] as? [String: String]) ?? [:]
                        output.screenshotPaths = (json["screenshots"] as? [String]) ?? []
                    }
                }

                if let errorLine = errStr.components(separatedBy: .newlines).first(where: { $0.hasPrefix("GUS_ERROR:") }) {
                    // Scrub credential values from error messages
                    var msg = String(errorLine.dropFirst("GUS_ERROR:".count))
                    for value in environment.values where !value.isEmpty {
                        msg = msg.replacingOccurrences(of: value, with: "***")
                    }
                    output.errorMessage = msg
                    output.success = false
                } else if proc.terminationStatus != 0 {
                    var msg = errStr.isEmpty ? "Process exited with code \(proc.terminationStatus)" : errStr
                    for value in environment.values where !value.isEmpty {
                        msg = msg.replacingOccurrences(of: value, with: "***")
                    }
                    output.errorMessage = msg
                    output.success = false
                }

                continuation.resume(returning: output)
            } catch {
                continuation.resume(returning: ScriptOutput(success: false, errorMessage: error.localizedDescription))
            }
        }
    }
}
