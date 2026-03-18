import Foundation
import UserNotifications
import AppKit
import os

/// Handles notification tap responses to open the appropriate window/view.
///
/// Notification `userInfo` keys:
/// - `type`: `"question"`, `"reminder"`, or `"timer"`
/// - `taskID`: UUID string (for question/reminder notifications)
/// - `projectID`: UUID string (for reminder notifications, optional)
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "NotificationDelegate")

    /// Called when user taps a notification while app is in background or closed.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let type = userInfo["type"] as? String ?? "unknown"
        let taskIDString = userInfo["taskID"] as? String
        let projectIDString = userInfo["projectID"] as? String

        logger.info("Notification tapped: type=\(type)")

        Task { @MainActor in
            // Activate the app
            AppActivation.bringAllWindowsToFront()

            switch type {
            case "question":
                // Agent question — open main window (task chat is there)
                if let taskIDString, let taskID = UUID(uuidString: taskIDString) {
                    NotificationCenter.default.post(
                        name: .openTaskChat,
                        object: nil,
                        userInfo: ["taskID": taskID]
                    )
                }
                openMainWindow()

            case "reminder":
                // Reminder — open project window if we have a project ID
                if let projectIDString, let projectID = UUID(uuidString: projectIDString) {
                    openProjectWindow(projectID: projectID)
                } else {
                    openMainWindow()
                }

            case "timer":
                // Timer warning — just open main window
                openMainWindow()

            default:
                openMainWindow()
            }
        }

        completionHandler()
    }

    /// Called when a notification arrives while the app is in the foreground.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Show banner + sound even when app is in foreground
        completionHandler([.banner, .sound])
    }

    // MARK: - Window Opening

    @MainActor
    private func openMainWindow() {
        for window in NSApp.windows {
            if let id = window.identifier?.rawValue, id.contains("main") {
                window.makeKeyAndOrderFront(nil)
                return
            }
        }
        // Fallback: try to find any non-menu-bar window
        AppActivation.bringAllWindowsToFront()
    }

    @MainActor
    private func openProjectWindow(projectID: UUID) {
        // Post a notification that the SwiftUI environment can pick up
        NotificationCenter.default.post(
            name: .notificationOpenProject,
            object: nil,
            userInfo: ["projectID": projectID]
        )
        // Also activate app
        AppActivation.bringAllWindowsToFront()
    }
}

// MARK: - Notification Names

extension Notification.Name {
    static let notificationOpenProject = Notification.Name("notificationOpenProject")
}
