import Foundation
import UserNotifications
import os

final class QuestionRouter: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.gus", category: "QuestionRouter")
    var whatsAppService: WhatsAppService?
    var emailEscalationService: EmailEscalationService?
    var escalationChain: EscalationChain = .default
    var notificationsEnabled: Bool = true

    // MARK: - Types

    enum Channel: String, Codable, Sendable, Equatable {
        case appNotification
        case whatsApp
        case slack
        case email
    }

    struct EscalationStep: Codable, Sendable, Equatable {
        let channel: Channel
        let delayMinutes: Int
    }

    struct EscalationChain: Codable, Sendable {
        let steps: [EscalationStep]

        static let `default` = EscalationChain(steps: [
            EscalationStep(channel: .appNotification, delayMinutes: 0),
            EscalationStep(channel: .whatsApp, delayMinutes: 10),
            EscalationStep(channel: .slack, delayMinutes: 20),
            EscalationStep(channel: .email, delayMinutes: 30),
        ])
    }

    struct PendingQuestion: Sendable {
        let taskID: UUID
        let messageID: UUID
        let content: String
        let askedAt: Date
        var lastEscalationStep: Int
    }

    // MARK: - Tracking

    private var pendingQuestions: [UUID: PendingQuestion] = [:]

    // MARK: - Held Escalations (during meetings/focus)

    var notificationsAllowed: Bool = true
    private var heldEscalations: [PendingQuestion] = []

    var heldEscalationCount: Int { heldEscalations.count }

    func holdEscalation(question: PendingQuestion) {
        heldEscalations.append(question)
    }

    func flushHeldEscalations() {
        for question in heldEscalations {
            sendAppNotification(question: question)
        }
        heldEscalations.removeAll()
    }

    func urgentHeldEscalations(thresholdMinutes: Int = 30) -> [PendingQuestion] {
        let threshold = TimeInterval(thresholdMinutes * 60)
        return heldEscalations.filter { Date().timeIntervalSince($0.askedAt) >= threshold }
    }

    // MARK: - Ask

    func ask(taskID: UUID, messageID: UUID, content: String) {
        let question = PendingQuestion(
            taskID: taskID,
            messageID: messageID,
            content: content,
            askedAt: Date(),
            lastEscalationStep: -1
        )
        pendingQuestions[messageID] = question

        if notificationsAllowed {
            sendAppNotification(question: question)
            pendingQuestions[messageID]?.lastEscalationStep = 0
        } else {
            holdEscalation(question: question)
        }
    }

    func resolve(messageID: UUID) {
        pendingQuestions.removeValue(forKey: messageID)
    }

    // MARK: - Escalation Check (call from timer)

    func checkEscalations() {
        guard notificationsAllowed else { return } // Don't escalate during meetings
        for (id, var question) in pendingQuestions {
            if shouldEscalate(question) {
                let nextStep = question.lastEscalationStep + 1
                guard nextStep < escalationChain.steps.count else { continue }

                let step = escalationChain.steps[nextStep]
                escalate(question: question, via: step.channel)
                question.lastEscalationStep = nextStep
                pendingQuestions[id] = question
            }
        }
    }

    func shouldEscalate(_ question: PendingQuestion) -> Bool {
        let nextStep = question.lastEscalationStep + 1
        guard nextStep < escalationChain.steps.count else { return false }

        let step = escalationChain.steps[nextStep]
        let elapsed = Date().timeIntervalSince(question.askedAt)
        return elapsed >= Double(step.delayMinutes * 60)
    }

    // MARK: - Channel Dispatch

    private func sendAppNotification(question: PendingQuestion) {
        guard notificationsEnabled else {
            logger.debug("Notifications disabled, skipping for: \(question.messageID)")
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Gus needs your input"
        content.body = question.content
        content.sound = .default
        content.userInfo = [
            "type": "question",
            "taskID": question.taskID.uuidString
        ]

        let request = UNNotificationRequest(
            identifier: question.messageID.uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
        logger.info("Sent app notification for question: \(question.messageID)")
    }

    private func escalate(question: PendingQuestion, via channel: Channel) {
        switch channel {
        case .appNotification:
            sendAppNotification(question: question)
        case .whatsApp:
            guard let service = whatsAppService, service.isEnabled else {
                logger.info("WhatsApp not configured, skipping escalation")
                return
            }
            Task {
                await service.sendTaskQuestion(
                    taskTitle: "Task",
                    question: question.content
                )
            }
        case .slack:
            logger.info("Slack escalation not yet implemented")
        case .email:
            guard let service = emailEscalationService, service.isAvailable else {
                logger.info("Email escalation not configured, skipping")
                return
            }
            Task {
                await service.sendEscalation(
                    taskTitle: "Task",
                    question: question.content
                )
            }
        }
    }
}
