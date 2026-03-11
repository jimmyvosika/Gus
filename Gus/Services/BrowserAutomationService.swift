import Foundation
import os

final class BrowserAutomationService: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus.app", category: "BrowserAutomation")
    let credentialVault: CredentialVault

    init(credentialVault: CredentialVault) {
        self.credentialVault = credentialVault
    }

    /// Execute a web task
    func execute(task: WebTask) async -> WebTaskResult {
        let startTime = Date()
        logger.info("Starting web task: \(task.name)")

        var result = WebTaskResult(success: false)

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

        // Build Playwright script
        let script = buildPlaywrightScript(
            steps: task.steps,
            username: username,
            password: password,
            downloadPath: task.downloadPath,
            screenshotOnFailure: task.screenshotOnFailure
        )

        // Execute via Node.js + Playwright
        var retries = 0
        while retries <= task.maxRetries {
            let output = await executeScript(script, downloadPath: task.downloadPath)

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
        username: String?,
        password: String?,
        downloadPath: String,
        screenshotOnFailure: Bool
    ) -> String {
        var lines: [String] = []
        lines.append("const { chromium } = require('playwright');")
        lines.append("")
        lines.append("(async () => {")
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
                if let username {
                    lines.append("    await page.fill('\(escapeJS(step.selector))', '\(escapeJS(username))');")
                }
            case .fillPassword:
                if let password {
                    lines.append("    await page.fill('\(escapeJS(step.selector))', '\(escapeJS(password))');")
                }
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
                let label = step.label.isEmpty ? UUID().uuidString : step.label
                let screenshotPath = "/tmp/gus-screenshot-\(label).png"
                lines.append("    await page.screenshot({ path: '\(escapeJS(screenshotPath))' });")
                lines.append("    results.screenshots.push('\(escapeJS(screenshotPath))');")
            case .extractText:
                lines.append("    const text_\(index) = await page.textContent('\(escapeJS(step.selector))');")
                lines.append("    results.extracted['\(escapeJS(step.label))'] = text_\(index);")
            }
        }

        lines.append("    console.log('GUS_RESULT:' + JSON.stringify(results));")
        lines.append("  } catch (error) {")
        if screenshotOnFailure {
            lines.append("    await page.screenshot({ path: '/tmp/gus-failure-screenshot.png' }).catch(() => {});")
            lines.append("    results.screenshots.push('/tmp/gus-failure-screenshot.png');")
        }
        lines.append("    console.error('GUS_ERROR:' + error.message);")
        lines.append("  } finally {")
        lines.append("    await browser.close();")
        lines.append("  }")
        lines.append("})();")

        return lines.joined(separator: "\n")
    }

    private func escapeJS(_ str: String) -> String {
        str.replacingOccurrences(of: "'", with: "\\'")
           .replacingOccurrences(of: "\n", with: "\\n")
    }

    // MARK: - Script Execution

    private struct ScriptOutput {
        var success: Bool
        var downloadedFiles: [String] = []
        var extractedData: [String: String] = [:]
        var screenshotPaths: [String] = []
        var errorMessage: String?
    }

    private func executeScript(_ script: String, downloadPath: String) async -> ScriptOutput {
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

            let stdout = Pipe()
            let stderr = Pipe()
            proc.standardOutput = stdout
            proc.standardError = stderr

            do {
                try proc.run()
                proc.waitUntilExit()

                let outData = stdout.fileHandleForReading.readDataToEndOfFile()
                let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                let outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = String(data: errData, encoding: .utf8) ?? ""

                var output = ScriptOutput(success: false)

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
                    output.errorMessage = String(errorLine.dropFirst("GUS_ERROR:".count))
                    output.success = false
                } else if proc.terminationStatus != 0 {
                    output.errorMessage = errStr.isEmpty ? "Process exited with code \(proc.terminationStatus)" : errStr
                    output.success = false
                }

                continuation.resume(returning: output)
            } catch {
                continuation.resume(returning: ScriptOutput(success: false, errorMessage: error.localizedDescription))
            }
        }
    }
}
