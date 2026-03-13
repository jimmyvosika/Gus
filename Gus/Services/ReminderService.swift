import Foundation
import SwiftData
import UserNotifications
import AppKit
import Combine

/// Fired reminder info displayed in the menu bar
struct FiredReminder: Identifiable {
    let id: UUID          // task ID
    let taskTitle: String
    let projectID: UUID?
    let projectName: String
    let projectColorHex: String
    let projectIconType: String
    let projectIconEmoji: String
    let projectLogoData: Data?
    let originalDate: Date
}

@Observable
final class ReminderService {
    private let modelContext: ModelContext

    /// Currently fired (due) reminders waiting to be acknowledged
    private(set) var firedReminders: [FiredReminder] = []

    /// Timer that checks for due reminders
    private var checkTimer: AnyCancellable?

    /// Track which tasks we've already fired so we don't re-fire each tick
    private var firedTaskIDs: Set<UUID> = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        startChecking()
    }

    deinit {
        checkTimer?.cancel()
    }

    // MARK: - Periodic Check

    private func startChecking() {
        // Check every 15 seconds for due reminders (first tick at 1 second)
        checkTimer = Timer.publish(every: 15, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.checkForDueReminders()
            }
    }

    func checkForDueReminders() {
        let now = Date()
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> {
                $0.reminderDate != nil && !$0.isCompleted
            }
        )
        guard let tasks = try? modelContext.fetch(descriptor) else { return }

        for task in tasks {
            guard let reminderDate = task.reminderDate,
                  reminderDate <= now,
                  !firedTaskIDs.contains(task.id) else { continue }

            // Fire this reminder
            firedTaskIDs.insert(task.id)

            let projectName = task.project?.name ?? "Unknown"
            let projectColorHex = task.project?.colorHex ?? "#888"
            let projectIconType = task.project?.iconType ?? "circle"
            let projectIconEmoji = task.project?.iconEmoji ?? ""
            let projectLogoData = task.project?.logoData

            let fired = FiredReminder(
                id: task.id,
                taskTitle: task.title,
                projectID: task.project?.id,
                projectName: projectName,
                projectColorHex: projectColorHex,
                projectIconType: projectIconType,
                projectIconEmoji: projectIconEmoji,
                projectLogoData: projectLogoData,
                originalDate: reminderDate
            )
            firedReminders.append(fired)

            // Play alert sound
            NSSound.beep()

            // Send system notification
            sendNotification(for: fired)

            // Post notification to open the menu bar
            NotificationCenter.default.post(name: .reminderFired, object: nil)
        }
    }

    // MARK: - Actions

    /// Acknowledge and dismiss a reminder (clears the reminder date)
    func acknowledge(_ reminder: FiredReminder) {
        firedReminders.removeAll { $0.id == reminder.id }
        firedTaskIDs.remove(reminder.id)
        clearReminderDate(taskID: reminder.id)
    }

    /// Snooze a reminder for N minutes
    func snooze(_ reminder: FiredReminder, minutes: Int) {
        firedReminders.removeAll { $0.id == reminder.id }
        firedTaskIDs.remove(reminder.id)

        let newDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        setReminderDate(taskID: reminder.id, date: newDate)
    }

    /// Cancel / dismiss a reminder without acknowledging (clears the reminder date)
    func cancel(_ reminder: FiredReminder) {
        firedReminders.removeAll { $0.id == reminder.id }
        firedTaskIDs.remove(reminder.id)
        clearReminderDate(taskID: reminder.id)
    }

    /// Whether there are any active fired reminders
    var hasActiveReminders: Bool {
        !firedReminders.isEmpty
    }

    // MARK: - Helpers

    private func clearReminderDate(taskID: UUID) {
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> { $0.id == taskID }
        )
        guard let task = try? modelContext.fetch(descriptor).first else { return }
        task.reminderDate = nil
        try? modelContext.save()
    }

    private func setReminderDate(taskID: UUID, date: Date) {
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate<ProjectTask> { $0.id == taskID }
        )
        guard let task = try? modelContext.fetch(descriptor).first else { return }
        task.reminderDate = date
        try? modelContext.save()
    }

    private func sendNotification(for reminder: FiredReminder) {
        let content = UNMutableNotificationContent()
        content.title = "Gus Reminder"
        content.body = "\(reminder.projectName): \(reminder.taskTitle)"
        content.sound = .default
        var info: [String: String] = [
            "type": "reminder",
            "taskID": reminder.id.uuidString
        ]
        if let projectID = reminder.projectID {
            info["projectID"] = projectID.uuidString
        }
        content.userInfo = info

        let request = UNNotificationRequest(
            identifier: "reminder-\(reminder.id.uuidString)",
            content: content,
            trigger: nil // deliver immediately
        )
        UNUserNotificationCenter.current().add(request)
    }
}
