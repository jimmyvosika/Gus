import AppKit

/// Helpers for activating the app and bringing windows to front.
/// With LSUIElement=false, Gus always shows in the Dock.
@MainActor
enum AppActivation {
    /// Activate the app and bring it to front (e.g. when opening a window from menu bar).
    static func showInDock() {
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Brings all open windows to front (useful from menu bar click).
    static func bringAllWindowsToFront() {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.isVisible && !isMenuBarPanel(window) {
            window.orderFrontRegardless()
        }
    }

    private static func isMenuBarPanel(_ window: NSWindow) -> Bool {
        window is NSPanel || window.level == .statusBar || window.level == .popUpMenu
    }
}
