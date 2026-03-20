import AppKit
import SwiftUI

/// AppDelegate that handles dock-icon clicks and ensures the main dashboard
/// opens on launch. SwiftUI's `MenuBarExtra` content is lazily loaded, so
/// we can't rely on views inside it to open windows at startup.
final class GusAppDelegate: NSObject, NSApplicationDelegate {

    /// Called when the user clicks the dock icon while the app is already running
    /// (or has no visible windows). This re-opens the main dashboard.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            // No visible windows — open the main dashboard
            openMainWindow()
        } else {
            // Windows exist but may be behind others — bring them forward
            AppActivation.bringAllWindowsToFront()
        }
        return false // we handled it
    }

    /// Called once the app has finished launching. Opens the main window so the
    /// user sees the dashboard immediately rather than having to click the menu bar.
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Appear in Dock as a regular app so the window can become frontmost
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Ensure Ollama is running so GUS can use local models for email triage
        ensureOllamaRunning()

        // Longer delay to give SwiftUI scenes time to create their NSWindow instances
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.openMainWindow()
        }
        // Belt-and-suspenders: a second attempt if the first fires before the window exists
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            self.openMainWindow()
        }
    }

    /// Launches Ollama if it isn't already running. Non-blocking — fires and forgets.
    private func ensureOllamaRunning() {
        Task.detached(priority: .utility) {
            // Quick health check first
            if let url = URL(string: "http://127.0.0.1:11434/api/tags") {
                var request = URLRequest(url: url)
                request.timeoutInterval = 2
                if let (_, response) = try? await URLSession.shared.data(for: request),
                   (response as? HTTPURLResponse)?.statusCode == 200 {
                    return // already running
                }
            }

            // Not running — try to launch Ollama (app bundle or Homebrew CLI)
            let ollamaAppPath = "/Applications/Ollama.app"
            let ollamaBrewPath = "/opt/homebrew/bin/ollama"

            if FileManager.default.fileExists(atPath: ollamaAppPath) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                process.arguments = ["-a", "Ollama"]
                try? process.run()
            } else if FileManager.default.fileExists(atPath: ollamaBrewPath) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: ollamaBrewPath)
                process.arguments = ["serve"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try? process.run()
            }

            // Wait for Ollama to become ready (up to 30 seconds)
            for _ in 0..<15 {
                try? await Task.sleep(for: .seconds(2))
                var healthRequest = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/tags")!)
                healthRequest.timeoutInterval = 2
                if let (_, resp) = try? await URLSession.shared.data(for: healthRequest),
                   (resp as? HTTPURLResponse)?.statusCode == 200 {
                    await MainActor.run {
                        NotificationCenter.default.post(name: .ollamaDidBecomeReady, object: nil)
                    }
                    return
                }
            }
        }
    }

    // MARK: - Helpers

    /// Finds and shows the "main" window, or posts a notification to open it.
    @MainActor
    private func openMainWindow() {
        // Try to find an existing main window by scene ID or title
        for window in NSApp.windows {
            let matchesID = window.identifier?.rawValue.contains("main") == true
            let matchesTitle = window.title == "Gus"
            if matchesID || matchesTitle {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                return
            }
        }

        // Fallback: post notification that DashboardAutoOpener handles via openWindow(id:)
        NotificationCenter.default.post(name: .openMainDashboard, object: nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Notification Name

extension Notification.Name {
    static let openMainDashboard = Notification.Name("openMainDashboard")
    static let ollamaDidBecomeReady = Notification.Name("ollamaDidBecomeReady")
}
