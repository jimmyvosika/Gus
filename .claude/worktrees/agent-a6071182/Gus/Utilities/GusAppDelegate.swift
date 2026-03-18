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
        // Small delay to let SwiftUI scenes register their windows first
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.openMainWindow()
        }
    }

    // MARK: - Helpers

    /// Finds and shows the "main" window, or posts a notification to open it.
    @MainActor
    private func openMainWindow() {
        // Try to find an existing main window first
        for window in NSApp.windows {
            if let id = window.identifier?.rawValue, id.contains("main") {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                return
            }
        }

        // Fallback: post notification that DashboardAutoOpener or another
        // listener can handle to open the window via SwiftUI's openWindow
        NotificationCenter.default.post(name: .openMainDashboard, object: nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Notification Name

extension Notification.Name {
    static let openMainDashboard = Notification.Name("openMainDashboard")
}
