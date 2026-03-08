import AppKit

/// Manages activation policy so the app appears in Cmd+Tab when windows
/// are open but hides back to menu-bar-only when all windows close.
@MainActor
enum AppActivation {
    private nonisolated(unsafe) static var windowCloseObserver: Any?

    /// Call when opening a window — shows the app in Dock + Cmd+Tab.
    static func showInDock() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        startObservingWindowClose()
    }

    /// Brings all open windows to front (useful from menu bar click).
    static func bringAllWindowsToFront() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.isVisible && !isMenuBarPanel(window) {
            window.orderFrontRegardless()
        }
        startObservingWindowClose()
    }

    // MARK: - Internal

    private static func startObservingWindowClose() {
        guard windowCloseObserver == nil else { return }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                hideFromDockIfNoWindows()
            }
        }
    }

    private static func hideFromDockIfNoWindows() {
        let hasVisibleWindow = NSApp.windows.contains { window in
            window.isVisible && !isMenuBarPanel(window)
        }
        if !hasVisibleWindow {
            NSApp.setActivationPolicy(.accessory)
            if let observer = windowCloseObserver {
                NotificationCenter.default.removeObserver(observer)
                windowCloseObserver = nil
            }
        }
    }

    private static func isMenuBarPanel(_ window: NSWindow) -> Bool {
        window is NSPanel || window.level == .statusBar || window.level == .popUpMenu
    }
}
