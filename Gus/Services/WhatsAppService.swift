import Foundation

/// Sends outbound WhatsApp messages via the WhatsApp Cloud API
@Observable
final class WhatsAppService: @unchecked Sendable {
    private(set) var isEnabled: Bool = false
    private(set) var lastSentAt: Date? = nil
    private(set) var lastError: String? = nil

    init() {
        isEnabled = KeychainHelper.isConfigured
    }

    func refreshConfiguration() {
        isEnabled = KeychainHelper.isConfigured
    }

    // MARK: - Send Message (freeform text — requires 24-hour user-initiated window)

    /// Send a freeform text message. Only works within 24 hours of the recipient messaging you first.
    func sendMessage(_ text: String) async {
        let payload: [String: Any] = [
            "messaging_product": "whatsapp",
            "to": recipientNumber ?? "",
            "type": "text",
            "text": ["body": text]
        ]
        await sendAPIRequest(payload: payload)
    }

    // MARK: - Send Template (business-initiated — always works)

    /// Send a pre-approved template message. Works anytime, no 24-hour window needed.
    func sendTemplate(name: String, languageCode: String = "en_US") async {
        let payload: [String: Any] = [
            "messaging_product": "whatsapp",
            "to": recipientNumber ?? "",
            "type": "template",
            "template": [
                "name": name,
                "language": ["code": languageCode]
            ] as [String: Any]
        ]
        await sendAPIRequest(payload: payload)
    }

    // MARK: - Shared API Request

    private var recipientNumber: String? {
        KeychainHelper.load(key: .recipientNumber)
    }

    private func sendAPIRequest(payload: [String: Any]) async {
        guard let accessToken = KeychainHelper.load(key: .accessToken),
              let phoneNumberID = KeychainHelper.load(key: .phoneNumberID),
              KeychainHelper.load(key: .recipientNumber) != nil else {
            lastError = "WhatsApp credentials not configured"
            return
        }

        let url = URL(string: "https://graph.facebook.com/v22.0/\(phoneNumberID)/messages")!

        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
            lastError = "Failed to serialize message"
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
            let responseBody = String(data: data, encoding: .utf8) ?? ""

            if statusCode == 200 {
                lastSentAt = Date()
                lastError = nil
                print("[WhatsApp] Sent OK: \(responseBody)")
            } else {
                // Parse error message from Meta's response JSON
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let error = json["error"] as? [String: Any],
                   let message = error["message"] as? String {
                    lastError = "HTTP \(statusCode): \(message)"
                } else {
                    lastError = "HTTP \(statusCode): \(String(responseBody.prefix(200)))"
                }
                print("[WhatsApp] Error: \(lastError ?? "")")
            }
        } catch {
            lastError = error.localizedDescription
            print("[WhatsApp] Network error: \(error)")
        }
    }

    // MARK: - Convenience Senders

    func sendAgentTaskCompleted(title: String, projectName: String) async {
        let text = "Agent completed: \(title)\nProject: \(projectName)"
        await sendMessage(text)
    }

    func sendBlockCompleted(projectName: String, durationMinutes: Int) async {
        let msg = "Block completed: \(projectName) (\(durationMinutes) min)"
        await sendMessage(msg)
    }

    func sendWeeklyGoalReached(projectName: String) async {
        let msg = "Weekly goal reached for \(projectName)!"
        await sendMessage(msg)
    }

    func sendTrustPatternGraduated(signature: String) async {
        let msg = "Trust pattern auto-approved: \(signature)"
        await sendMessage(msg)
    }

    func sendPolicyAlert(tool: String, risk: String, decision: String) async {
        let msg = "Policy alert: \(tool) [\(risk)] -> \(decision)"
        await sendMessage(msg)
    }

    func sendTaskCreated(title: String, projectName: String) async {
        let msg = "Task added: \"\(title)\" to \(projectName)"
        await sendMessage(msg)
    }

    func sendOvernightBatchCompleted(completed: Int, failed: Int) async {
        let total = completed + failed
        let emoji = failed > 0 ? "⚠️" : "✅"
        let msg = "\(emoji) Overnight batch done: \(completed)/\(total) completed" +
            (failed > 0 ? ", \(failed) failed" : "")
        await sendMessage(msg)
    }

    func sendTaskQuestion(taskTitle: String, question: String) async {
        await sendMessage("🤖 Gus has a question about \"\(taskTitle)\":\n\n\(question)\n\nReply in the Gus app to continue.")
    }
}
