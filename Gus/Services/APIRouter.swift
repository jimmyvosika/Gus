import Foundation
import SwiftData

/// Routes incoming HTTP API requests to the appropriate handler.
/// Each request gets its own ModelContext for thread safety.
struct APIRouter {
    let modelContext: ModelContext
    var workbenchManager: WorkbenchManager?
    var workGraphService: WorkGraphService?
    var agentScheduler: AgentScheduler?

    init(modelContext: ModelContext, workbenchManager: WorkbenchManager? = nil, workGraphService: WorkGraphService? = nil) {
        self.modelContext = modelContext
        self.workbenchManager = workbenchManager
        self.workGraphService = workGraphService
    }

    /// Route a request and return an HTTP response string
    func route(method: String, path: String, body: Data?) -> String {
        // Strip query string for routing
        let routePath = path.components(separatedBy: "?").first ?? path
        let query = parseQuery(from: path)

        switch (method, routePath) {

        // MARK: - Policy Evaluation
        case ("POST", "/v1/policy/evaluate"):
            return handlePolicyEvaluate(body: body)

        // MARK: - Policy Rules
        case ("GET", "/v1/policy/rules"):
            return handleListRules(query: query)

        case ("POST", "/v1/policy/rules"):
            return handleCreateRule(body: body)

        // MARK: - Audit Log
        case ("GET", "/v1/audit/log"):
            return handleAuditLog(query: query)

        // MARK: - Trust Patterns
        case ("POST", "/v1/policy/approve"):
            return handleApproval(body: body)

        case ("GET", "/v1/trust/patterns"):
            return handleListTrustPatterns()

        // MARK: - WhatsApp Webhook
        case ("GET", "/v1/whatsapp/webhook"):
            return handleWhatsAppVerification(query: query)

        case ("POST", "/v1/whatsapp/webhook"):
            return handleWhatsAppIncoming(body: body)

        // MARK: - Workbench
        case ("POST", "/v1/workbench/start"):
            return handleWorkbenchStart(body: body)

        case ("POST", "/v1/workbench/stop"):
            return handleWorkbenchStop(body: body)

        case ("POST", "/v1/workbench/input"):
            return handleWorkbenchInput(body: body)

        case ("GET", "/v1/workbench/sessions"):
            return handleWorkbenchList(query: query)

        case ("GET", "/v1/workbench/log"):
            return handleWorkbenchLog(query: query)

        case ("GET", "/v1/workbench/status"):
            return handleWorkbenchSessionStatus(query: query)

        // MARK: - Work Graph
        case ("POST", "/v1/workgraph/ingest"):
            return handleWorkGraphIngest(body: body)

        case ("GET", "/v1/workgraph/items"):
            return handleWorkGraphItems(query: query)

        case ("POST", "/v1/workgraph/items/status"):
            return handleWorkGraphItemStatus(body: body)

        case ("GET", "/v1/workgraph/transcripts"):
            return handleWorkGraphTranscripts()

        // MARK: - Overnight Batch
        case ("POST", "/v1/batch/start"):
            return handleBatchStart()

        case ("GET", "/v1/batch/status"):
            return handleBatchStatus()

        case ("POST", "/v1/batch/review"):
            return handleBatchReview()

        case ("GET", "/v1/batch/history"):
            return handleBatchHistory(query: query)

        // MARK: - Tonight's Queue
        case ("POST", "/v1/batch/queue/add"):
            return handleQueueAdd(body: body)

        case ("GET", "/v1/batch/queue"):
            return handleQueueList()

        case ("DELETE", "/v1/batch/queue/remove"):
            return handleQueueRemove(body: body)

        case ("DELETE", "/v1/batch/queue/clear"):
            return handleQueueClear()

        // MARK: - Email
        case ("GET", "/v1/email/accounts"):
            return handleEmailAccounts()

        case ("GET", "/v1/email/messages"):
            return handleEmailMessages(query: query)

        case ("GET", "/v1/email/unread"):
            return handleEmailUnread()

        case ("POST", "/v1/email/send"):
            return handleEmailSend(body: body)

        // MARK: - Status
        case ("GET", "/v1/status"):
            return handleStatus()

        default:
            return httpResponse(status: 404, body: #"{"error":"Not found","path":"\#(routePath)"}"#)
        }
    }

    // MARK: - Policy Evaluation

    private func handlePolicyEvaluate(body: Data?) -> String {
        guard let body,
              let request = try? JSONDecoder().decode(PolicyRequest.self, from: body) else {
            return httpResponse(status: 400, body: #"{"error":"Invalid request body. Expected JSON with: agent, tool"}"#)
        }

        let engine = PolicyEngine(modelContext: modelContext)
        let decision = engine.evaluate(request: request)

        guard let responseData = try? JSONEncoder().encode(decision),
              let responseString = String(data: responseData, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Failed to encode decision"}"#)
        }

        return httpResponse(status: 200, body: responseString)
    }

    // MARK: - Policy Rules

    private func handleListRules(query: [String: String]) -> String {
        let engine = PolicyEngine(modelContext: modelContext)
        let rules = engine.allRules()

        // Optional project_id filter
        let filteredRules: [PolicyRule]
        if let projectIDStr = query["project_id"],
           let projectID = UUID(uuidString: projectIDStr) {
            filteredRules = rules.filter { $0.projectID == projectID }
        } else {
            filteredRules = rules
        }

        let ruleItems = filteredRules.map { rule -> [String: Any] in
            [
                "id": rule.id.uuidString,
                "name": rule.name,
                "scope": rule.scopeRaw,
                "agent": rule.agentRaw,
                "toolPattern": rule.toolPattern,
                "commandPattern": rule.commandPattern,
                "pathPattern": rule.pathPattern,
                "riskLevel": rule.riskLevelRaw,
                "action": rule.actionRaw,
                "isEnabled": rule.isEnabled,
                "priority": rule.priority,
            ]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: ["rules": ruleItems]),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }

        return httpResponse(status: 200, body: json)
    }

    private func handleCreateRule(body: Data?) -> String {
        guard let body,
              let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let name = dict["name"] as? String else {
            return httpResponse(status: 400, body: #"{"error":"Missing required field: name"}"#)
        }

        let rule = PolicyRule(
            name: name,
            scope: PolicyScope(rawValue: dict["scope"] as? String ?? "global") ?? .global,
            agent: AgentType(rawValue: dict["agent"] as? String ?? "any") ?? .any,
            toolPattern: dict["toolPattern"] as? String ?? "*",
            commandPattern: dict["commandPattern"] as? String ?? "",
            pathPattern: dict["pathPattern"] as? String ?? "",
            riskLevel: RiskLevel(rawValue: dict["riskLevel"] as? String ?? "medium") ?? .medium,
            action: PolicyAction(rawValue: dict["action"] as? String ?? "ask") ?? .ask,
            priority: dict["priority"] as? Int ?? 0
        )

        if let projectIDStr = dict["projectID"] as? String {
            rule.projectID = UUID(uuidString: projectIDStr)
        }

        modelContext.insert(rule)
        try? modelContext.save()

        return httpResponse(status: 200, body: #"{"id":"\#(rule.id.uuidString)","status":"created"}"#)
    }

    // MARK: - Audit Log

    private func handleAuditLog(query: [String: String]) -> String {
        let limit = Int(query["limit"] ?? "50") ?? 50

        let engine = PolicyEngine(modelContext: modelContext)
        var entries = engine.recentAuditEntries(limit: limit)

        // Optional filters
        if let agent = query["agent"] {
            entries = entries.filter { $0.agentRaw == agent }
        }
        if let risk = query["risk"] {
            entries = entries.filter { $0.riskLevelRaw == risk }
        }

        let items = entries.map { entry -> [String: Any] in
            [
                "id": entry.id.uuidString,
                "sessionID": entry.sessionID,
                "agent": entry.agentRaw,
                "tool": entry.tool,
                "argumentsSummary": entry.argumentsSummary,
                "riskLevel": entry.riskLevelRaw,
                "decision": entry.decisionRaw,
                "timestamp": ISO8601DateFormatter().string(from: entry.timestamp),
            ]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: ["entries": items, "count": items.count]),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }

        return httpResponse(status: 200, body: json)
    }

    // MARK: - Trust Patterns

    private func handleApproval(body: Data?) -> String {
        guard let body,
              let request = try? JSONDecoder().decode(PolicyRequest.self, from: body) else {
            return httpResponse(status: 400, body: #"{"error":"Invalid request body. Expected JSON with: agent, tool"}"#)
        }

        let engine = PolicyEngine(modelContext: modelContext)
        let projectID = engine.buildToolSignature(tool: request.tool, arguments: request.arguments)
        // Resolve project for scoped trust
        let resolvedProjectID: UUID? = nil // project resolution from cwd would go here
        engine.recordUserApproval(request: request, projectID: resolvedProjectID)

        _ = projectID // suppress unused warning

        return httpResponse(status: 200, body: #"{"status":"recorded"}"#)
    }

    private func handleListTrustPatterns() -> String {
        let engine = PolicyEngine(modelContext: modelContext)
        let patterns = engine.allTrustPatterns()

        let items = patterns.map { pattern -> [String: Any] in
            [
                "id": pattern.id.uuidString,
                "agent": pattern.agentRaw,
                "toolSignature": pattern.toolSignature,
                "approvalCount": pattern.approvalCount,
                "autoApproveThreshold": pattern.autoApproveThreshold,
                "isAutoApproved": pattern.isAutoApproved,
                "projectID": pattern.projectID?.uuidString ?? "",
            ]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: ["patterns": items]),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }

        return httpResponse(status: 200, body: json)
    }

    // MARK: - WhatsApp Webhook

    /// Meta verification handshake (hub.mode, hub.verify_token, hub.challenge)
    private func handleWhatsAppVerification(query: [String: String]) -> String {
        let mode = query["hub.mode"] ?? ""
        let token = query["hub.verify_token"] ?? ""
        let challenge = query["hub.challenge"] ?? ""

        guard mode == "subscribe" else {
            return httpResponse(status: 400, body: #"{"error":"Invalid mode"}"#)
        }

        let storedToken = KeychainHelper.load(key: .verifyToken) ?? ""
        guard !storedToken.isEmpty, token == storedToken else {
            return httpResponse(status: 403, body: #"{"error":"Token mismatch"}"#)
        }

        // Return the challenge as plain text (Meta expects this)
        let bodyData = challenge.data(using: .utf8) ?? Data()
        return """
        HTTP/1.1 200 OK\r
        Content-Type: text/plain\r
        Content-Length: \(bodyData.count)\r
        Connection: close\r
        \r
        \(challenge)
        """
    }

    /// Process incoming WhatsApp message
    private func handleWhatsAppIncoming(body: Data?) -> String {
        guard let body,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return httpResponse(status: 400, body: #"{"error":"Invalid body"}"#)
        }

        // Extract message text from WhatsApp webhook payload
        guard let entry = (json["entry"] as? [[String: Any]])?.first,
              let changes = (entry["changes"] as? [[String: Any]])?.first,
              let value = changes["value"] as? [String: Any],
              let messages = (value["messages"] as? [[String: Any]])?.first,
              let text = (messages["text"] as? [String: Any])?["body"] as? String else {
            // Status update or other non-message event — acknowledge
            return httpResponse(status: 200, body: #"{"status":"ok"}"#)
        }

        // Sender verification — extract phone and check allowed list
        let senderPhone: String = {
            if let contacts = value["contacts"] as? [[String: Any]],
               let waID = contacts.first?["wa_id"] as? String {
                return waID
            }
            return messages["from"] as? String ?? ""
        }()

        let normalizedSender = senderPhone.trimmingCharacters(in: CharacterSet(charactersIn: "+"))
        let allowedSenders = KeychainHelper.allowedSenderNumbers
        if !allowedSenders.isEmpty && !allowedSenders.contains(normalizedSender) {
            return httpResponse(status: 200, body: #"{"status":"ignored","reason":"sender_not_allowed"}"#)
        }

        // Parse the message
        let parser = MessageParser()
        let command = parser.parse(text)

        var replyText: String

        switch command.type {
        case .taskAdd(let title, let projectName, let recurring, let estimatedMinutes, let isAITask):
            // Find project by name (case-insensitive)
            let descriptor = FetchDescriptor<Project>(
                predicate: #Predicate { $0.isActive && !$0.isArchived }
            )
            let projects = (try? modelContext.fetch(descriptor)) ?? []
            let matchedProject = projects.first {
                $0.name.lowercased() == projectName.lowercased()
            }

            if let project = matchedProject {
                let task = ProjectTask(title: title, project: project)
                if let minutes = estimatedMinutes {
                    task.estimatedMinutes = minutes
                }
                if let schedule = recurring {
                    task.isRecurring = true
                    task.recurringSchedule = schedule
                }
                task.isAITask = isAITask
                modelContext.insert(task)
                try? modelContext.save()

                NotificationCenter.default.post(name: .taskDataDidChange, object: nil)

                var details = "\"\(title)\" added to \(project.name)"
                if let schedule = recurring { details += " (recurring: \(schedule))" }
                if let minutes = estimatedMinutes { details += " (\(minutes) min)" }
                if isAITask { details += " [AI]" }
                replyText = details
            } else {
                let projectNames = projects.map { $0.name }.joined(separator: ", ")
                replyText = "Project \"\(projectName)\" not found. Available: \(projectNames)"
            }

        case .statusQuery(let projectName):
            replyText = buildStatusReply(projectName: projectName)

        case .unknown:
            replyText = "Commands:\n• add <task> to <project>\n• add <task> to <project>, every Thursday 30m\n• status\n• status <project>"
        }

        // Post reply notification so WhatsAppService can send it
        NotificationCenter.default.post(
            name: .whatsAppReply,
            object: nil,
            userInfo: ["text": replyText]
        )

        return httpResponse(status: 200, body: #"{"status":"processed"}"#)
    }

    /// Compute the start of the current week (most recent Monday at midnight).
    private func currentWeekStart() -> Date {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone.current
        return cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
    }

    /// Compute weekly progress (minutes worked) for a project since the given week start.
    private func weeklyMinutes(for project: Project, since weekStart: Date) -> Int {
        let projectID = project.persistentModelID
        let descriptor = FetchDescriptor<Session>(
            predicate: #Predicate<Session> { session in
                session.startTimestamp >= weekStart
            }
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        let projectSessions = sessions.filter { $0.project?.persistentModelID == projectID }
        let totalSeconds = projectSessions.reduce(0) { $0 + $1.activeSeconds }
        return totalSeconds / 60
    }

    /// Count completed and pending tasks for a project.
    private func taskCounts(for project: Project) -> (done: Int, pending: Int) {
        let tasks = project.tasks ?? []
        let done = tasks.filter { $0.isCompleted }.count
        let pending = tasks.filter { !$0.isCompleted }.count
        return (done, pending)
    }

    /// Build a status reply for WhatsApp (project-specific or global).
    private func buildStatusReply(projectName: String?) -> String {
        let weekStart = currentWeekStart()

        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived }
        )
        let projects = (try? modelContext.fetch(descriptor)) ?? []

        if let name = projectName {
            guard let project = projects.first(where: { $0.name.lowercased() == name.lowercased() }) else {
                return "Project \"\(name)\" not found."
            }
            let worked = weeklyMinutes(for: project, since: weekStart)
            let goal = project.weeklyGoalMinutes
            let pct = goal > 0 ? (worked * 100) / goal : 0
            let counts = taskCounts(for: project)
            return """
            *\(project.name)*
            Weekly goal: \(goal) min
            This week: \(worked)/\(goal) min (\(pct)%)
            Tasks: \(counts.done) done, \(counts.pending) pending
            """
        } else {
            guard !projects.isEmpty else {
                return "No active projects."
            }
            var lines: [String] = ["*Gus Status*"]
            for project in projects {
                let worked = weeklyMinutes(for: project, since: weekStart)
                let goal = project.weeklyGoalMinutes
                let pct = goal > 0 ? (worked * 100) / goal : 0
                lines.append("\(project.name): \(worked)/\(goal)m (\(pct)%)")
            }
            return lines.joined(separator: "\n")
        }
    }

    // MARK: - Workbench

    private func handleWorkbenchStart(body: Data?) -> String {
        guard let manager = workbenchManager else {
            return httpResponse(status: 500, body: #"{"error":"Workbench manager not available"}"#)
        }
        guard let body,
              let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let command = dict["command"] as? String else {
            return httpResponse(status: 400, body: #"{"error":"Missing required field: command"}"#)
        }

        let cwd = dict["cwd"] as? String ?? ""
        let projectIDStr = dict["project_id"] as? String
        let projectID = projectIDStr.flatMap { UUID(uuidString: $0) }
        let agentStr = dict["agent"] as? String ?? "any"
        let agent = AgentType(rawValue: agentStr) ?? .any
        let label = dict["label"] as? String ?? ""

        let session = manager.startSession(
            command: command,
            workingDirectory: cwd,
            projectID: projectID,
            agent: agent,
            label: label
        )

        let response: [String: Any] = [
            "session_id": session.id.uuidString,
            "status": session.statusRaw,
            "tmux": session.usedTmux,
            "tmux_name": session.tmuxSessionName,
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: response),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    private func handleWorkbenchStop(body: Data?) -> String {
        guard let manager = workbenchManager else {
            return httpResponse(status: 500, body: #"{"error":"Workbench manager not available"}"#)
        }
        guard let body,
              let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let sessionIDStr = dict["session_id"] as? String,
              let sessionID = UUID(uuidString: sessionIDStr) else {
            return httpResponse(status: 400, body: #"{"error":"Missing required field: session_id"}"#)
        }

        manager.stopSession(id: sessionID)
        return httpResponse(status: 200, body: #"{"status":"stopped"}"#)
    }

    private func handleWorkbenchInput(body: Data?) -> String {
        guard let manager = workbenchManager else {
            return httpResponse(status: 500, body: #"{"error":"Workbench manager not available"}"#)
        }
        guard let body,
              let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let sessionIDStr = dict["session_id"] as? String,
              let sessionID = UUID(uuidString: sessionIDStr),
              let text = dict["text"] as? String else {
            return httpResponse(status: 400, body: #"{"error":"Missing required fields: session_id, text"}"#)
        }

        manager.sendInput(id: sessionID, text: text)
        return httpResponse(status: 200, body: #"{"status":"sent"}"#)
    }

    private func handleWorkbenchList(query: [String: String]) -> String {
        guard let manager = workbenchManager else {
            return httpResponse(status: 500, body: #"{"error":"Workbench manager not available"}"#)
        }

        var sessions = manager.allSessions()

        // Optional status filter
        if let statusStr = query["status"],
           let status = WorkbenchStatus(rawValue: statusStr) {
            sessions = sessions.filter { $0.status == status }
        }

        // Optional project filter
        if let projectIDStr = query["project_id"],
           let projectID = UUID(uuidString: projectIDStr) {
            sessions = sessions.filter { $0.projectID == projectID }
        }

        let items = sessions.map { session -> [String: Any] in
            [
                "id": session.id.uuidString,
                "label": session.label,
                "command": session.command,
                "status": session.statusRaw,
                "agent": session.agentRaw,
                "tmux": session.usedTmux,
                "output_bytes": session.outputBytes,
                "created_at": ISO8601DateFormatter().string(from: session.createdAt),
            ]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: ["sessions": items, "count": items.count]),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    private func handleWorkbenchLog(query: [String: String]) -> String {
        guard let manager = workbenchManager else {
            return httpResponse(status: 500, body: #"{"error":"Workbench manager not available"}"#)
        }
        guard let sessionIDStr = query["session_id"],
              let sessionID = UUID(uuidString: sessionIDStr) else {
            return httpResponse(status: 400, body: #"{"error":"Missing required query: session_id"}"#)
        }

        let fromByte = Int(query["from_byte"] ?? "0") ?? 0
        let (content, position) = manager.readLog(id: sessionID, fromByte: fromByte)

        let response: [String: Any] = [
            "content": content,
            "position": position,
            "from_byte": fromByte,
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: response),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    private func handleWorkbenchSessionStatus(query: [String: String]) -> String {
        guard let manager = workbenchManager else {
            return httpResponse(status: 500, body: #"{"error":"Workbench manager not available"}"#)
        }
        guard let sessionIDStr = query["session_id"],
              let sessionID = UUID(uuidString: sessionIDStr) else {
            return httpResponse(status: 400, body: #"{"error":"Missing required query: session_id"}"#)
        }

        let sessions = manager.allSessions()
        guard let session = sessions.first(where: { $0.id == sessionID }) else {
            return httpResponse(status: 404, body: #"{"error":"Session not found"}"#)
        }

        let response: [String: Any] = [
            "id": session.id.uuidString,
            "label": session.label,
            "command": session.command,
            "working_directory": session.workingDirectory,
            "status": session.statusRaw,
            "agent": session.agentRaw,
            "tmux_name": session.tmuxSessionName,
            "tmux": session.usedTmux,
            "pid": session.pid,
            "exit_code": session.exitCode,
            "output_bytes": session.outputBytes,
            "log_path": session.logFilePath,
            "created_at": ISO8601DateFormatter().string(from: session.createdAt),
            "started_at": session.startedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "",
            "stopped_at": session.stoppedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "",
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: response),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    // MARK: - Work Graph

    private func handleWorkGraphIngest(body: Data?) -> String {
        guard let wg = workGraphService else {
            return httpResponse(status: 500, body: #"{"error":"Work graph service not available"}"#)
        }
        guard let body,
              let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let text = dict["text"] as? String, !text.isEmpty else {
            return httpResponse(status: 400, body: #"{"error":"Missing required field: text"}"#)
        }

        let title = dict["title"] as? String ?? "Imported \(ISO8601DateFormatter().string(from: Date()))"
        let providerStr = dict["provider"] as? String ?? "claude"
        let provider = LLMProvider(rawValue: providerStr) ?? .claude
        let model = dict["model"] as? String

        // Start ingestion asynchronously
        let transcriptID = UUID()
        Task {
            _ = try? await wg.ingestText(
                text: text,
                title: title,
                provider: provider,
                model: model
            )
        }

        return httpResponse(status: 200, body: #"{"transcript_id":"\#(transcriptID.uuidString)","status":"processing"}"#)
    }

    private func handleWorkGraphItems(query: [String: String]) -> String {
        guard let wg = workGraphService else {
            return httpResponse(status: 500, body: #"{"error":"Work graph service not available"}"#)
        }

        let projectID = query["project_id"].flatMap { UUID(uuidString: $0) }
        let status = query["status"].flatMap { WorkItemStatus(rawValue: $0) }
        let limit = Int(query["limit"] ?? "100") ?? 100

        var items = wg.allWorkItems(projectID: projectID, status: status)
        if items.count > limit { items = Array(items.prefix(limit)) }

        let serialized = items.map { item -> [String: Any] in
            [
                "id": item.id.uuidString,
                "title": item.title,
                "body": item.body,
                "status": item.statusRaw,
                "project": item.project?.name ?? "",
                "assignee": item.assignee,
                "estimated_minutes": item.estimatedMinutes,
                "confidence": item.confidence,
                "tags": item.tags,
                "auto_execute": item.isAutoExecute,
            ]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: ["items": serialized, "count": serialized.count]),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    private func handleWorkGraphItemStatus(body: Data?) -> String {
        guard let wg = workGraphService else {
            return httpResponse(status: 500, body: #"{"error":"Work graph service not available"}"#)
        }
        guard let body,
              let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let itemIDStr = dict["item_id"] as? String,
              let _ = UUID(uuidString: itemIDStr),
              let statusStr = dict["status"] as? String,
              let status = WorkItemStatus(rawValue: statusStr) else {
            return httpResponse(status: 400, body: #"{"error":"Missing required fields: item_id, status"}"#)
        }

        let items = wg.allWorkItems()
        guard let item = items.first(where: { $0.id.uuidString == itemIDStr }) else {
            return httpResponse(status: 404, body: #"{"error":"Work item not found"}"#)
        }

        wg.updateStatus(item, to: status)
        return httpResponse(status: 200, body: #"{"status":"updated"}"#)
    }

    private func handleWorkGraphTranscripts() -> String {
        guard let wg = workGraphService else {
            return httpResponse(status: 500, body: #"{"error":"Work graph service not available"}"#)
        }

        let transcripts = wg.allTranscripts()

        let serialized = transcripts.map { t -> [String: Any] in
            [
                "id": t.id.uuidString,
                "title": t.title,
                "status": t.statusRaw,
                "format": t.formatRaw,
                "provider": t.providerRaw,
                "extracted_items": t.extractedItemCount,
                "processing_duration": t.processingDurationSeconds,
                "error": t.errorMessage,
                "created_at": ISO8601DateFormatter().string(from: t.createdAt),
            ]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: ["transcripts": serialized, "count": serialized.count]),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    // MARK: - Overnight Batch

    private func handleBatchStart() -> String {
        guard let scheduler = agentScheduler else {
            return httpResponse(status: 500, body: #"{"error":"Overnight scheduler not available"}"#)
        }
        guard scheduler.batchState != .running else {
            return httpResponse(status: 409, body: #"{"error":"Batch already running"}"#)
        }

        scheduler.runNow()

        let response: [String: Any] = [
            "status": scheduler.batchState.rawValue,
            "batch_id": scheduler.currentBatchID?.uuidString ?? "",
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: response),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    private func handleBatchStatus() -> String {
        guard let scheduler = agentScheduler else {
            return httpResponse(status: 500, body: #"{"error":"Overnight scheduler not available"}"#)
        }

        var response: [String: Any] = [
            "state": scheduler.batchState.rawValue,
            "enabled": scheduler.isEnabled,
            "start_hour": scheduler.startHour,
            "end_hour": scheduler.endHour,
            "in_overnight_window": scheduler.isWithinOvernightWindow(),
        ]

        if let nextRun = scheduler.nextScheduledRun {
            response["next_run"] = ISO8601DateFormatter().string(from: nextRun)
        }

        if let batchID = scheduler.currentBatchID {
            response["batch_id"] = batchID.uuidString
        }

        guard let data = try? JSONSerialization.data(withJSONObject: response),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    private func handleBatchReview() -> String {
        guard let scheduler = agentScheduler else {
            return httpResponse(status: 500, body: #"{"error":"Overnight scheduler not available"}"#)
        }

        scheduler.markBatchReviewed()
        return httpResponse(status: 200, body: #"{"status":"reviewed"}"#)
    }

    private func handleBatchHistory(query: [String: String]) -> String {
        guard let scheduler = agentScheduler else {
            return httpResponse(status: 500, body: #"{"error":"Overnight scheduler not available"}"#)
        }

        let limit = Int(query["limit"] ?? "20") ?? 20
        var batches = scheduler.allBatches()
        if batches.count > limit { batches = Array(batches.prefix(limit)) }

        let serialized = batches.map { batch -> [String: Any] in
            [
                "id": batch.id.uuidString,
                "status": batch.statusRaw,
                "total_items": batch.totalItems,
                "completed_items": batch.completedItems,
                "failed_items": batch.failedItems,
                "duration": batch.durationFormatted,
                "started_at": batch.startedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "",
                "completed_at": batch.completedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "",
                "created_at": ISO8601DateFormatter().string(from: batch.createdAt),
            ]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: ["batches": serialized, "count": serialized.count]),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    // MARK: - Tonight's Queue

    private func handleQueueAdd(body: Data?) -> String {
        guard let scheduler = agentScheduler else {
            return httpResponse(status: 500, body: #"{"error":"Overnight scheduler not available"}"#)
        }
        guard let body,
              let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return httpResponse(status: 400, body: #"{"error":"Invalid request body"}"#)
        }

        let label = dict["label"] as? String ?? ""
        let command = dict["command"] as? String ?? ""
        let executionTypeStr = dict["execution_type"] as? String ?? "shell"
        let executionType = TonightExecutionType(rawValue: executionTypeStr) ?? .shell
        let workingDirectory = dict["cwd"] as? String ?? ""
        let projectIDStr = dict["project_id"] as? String
        let projectID = projectIDStr.flatMap { UUID(uuidString: $0) }

        // If a work_item_id is provided, queue from WorkItem
        if let itemIDStr = dict["work_item_id"] as? String,
           let itemID = UUID(uuidString: itemIDStr) {
            let allItems = (try? modelContext.fetch(FetchDescriptor<WorkItem>())) ?? []
            if let item = allItems.first(where: { $0.id == itemID }) {
                scheduler.queueForTonight(workItem: item, executionType: executionType)
                return httpResponse(status: 200, body: #"{"status":"queued","source":"work_item"}"#)
            } else {
                return httpResponse(status: 404, body: #"{"error":"Work item not found"}"#)
            }
        }

        // Custom command entry
        guard !command.isEmpty else {
            return httpResponse(status: 400, body: #"{"error":"Missing required field: command (or work_item_id)"}"#)
        }

        scheduler.queueCustomCommand(
            label: label.isEmpty ? String(command.prefix(40)) : label,
            command: command,
            executionType: executionType,
            workingDirectory: workingDirectory,
            projectID: projectID
        )

        return httpResponse(status: 200, body: #"{"status":"queued","source":"custom"}"#)
    }

    private func handleQueueList() -> String {
        guard let scheduler = agentScheduler else {
            return httpResponse(status: 500, body: #"{"error":"Overnight scheduler not available"}"#)
        }

        let entries = scheduler.fetchTonightQueue()
        let serialized = entries.map { entry -> [String: Any] in
            [
                "id": entry.id.uuidString,
                "label": entry.label,
                "command": entry.command,
                "execution_type": entry.executionTypeRaw,
                "status": entry.statusRaw,
                "sort_order": entry.sortOrder,
                "estimated_minutes": entry.estimatedMinutes,
                "project_id": entry.projectID?.uuidString ?? "",
                "work_item_id": entry.workItemID?.uuidString ?? "",
                "created_at": ISO8601DateFormatter().string(from: entry.createdAt),
            ]
        }

        let pending = entries.filter { $0.isQueued }.count
        let estimate = entries.filter { $0.isQueued }.reduce(0) { $0 + $1.estimatedMinutes }

        guard let data = try? JSONSerialization.data(withJSONObject: [
            "entries": serialized,
            "count": serialized.count,
            "pending": pending,
            "estimated_minutes": estimate,
        ]),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }
        return httpResponse(status: 200, body: json)
    }

    private func handleQueueRemove(body: Data?) -> String {
        guard let scheduler = agentScheduler else {
            return httpResponse(status: 500, body: #"{"error":"Overnight scheduler not available"}"#)
        }
        guard let body,
              let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let entryIDStr = dict["entry_id"] as? String,
              let entryID = UUID(uuidString: entryIDStr) else {
            return httpResponse(status: 400, body: #"{"error":"Missing required field: entry_id"}"#)
        }

        scheduler.removeFromQueue(id: entryID)
        return httpResponse(status: 200, body: #"{"status":"removed"}"#)
    }

    private func handleQueueClear() -> String {
        guard let scheduler = agentScheduler else {
            return httpResponse(status: 500, body: #"{"error":"Overnight scheduler not available"}"#)
        }

        scheduler.clearTonightQueue()
        return httpResponse(status: 200, body: #"{"status":"cleared"}"#)
    }

    // MARK: - Status

    private func handleStatus() -> String {
        let status: [String: Any] = [
            "app": "Gus",
            "version": "1.0.0",
            "autopilot": true,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: status),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization failed"}"#)
        }

        return httpResponse(status: 200, body: json)
    }

    // MARK: - Helpers

    private func parseQuery(from path: String) -> [String: String] {
        guard let queryString = path.components(separatedBy: "?").dropFirst().first else { return [:] }
        var result: [String: String] = [:]
        for pair in queryString.components(separatedBy: "&") {
            let kv = pair.components(separatedBy: "=")
            if kv.count == 2 {
                result[kv[0]] = kv[1].removingPercentEncoding ?? kv[1]
            }
        }
        return result
    }

    private func httpResponse(status: Int, body: String) -> String {
        let statusText: String = switch status {
        case 200: "OK"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 500: "Internal Server Error"
        default: "Unknown"
        }

        let bodyData = body.data(using: .utf8) ?? Data()
        return """
        HTTP/1.1 \(status) \(statusText)\r
        Content-Type: application/json\r
        Content-Length: \(bodyData.count)\r
        Connection: close\r
        \r
        \(body)
        """
    }

    // MARK: - Email Handlers

    private func handleEmailAccounts() -> String {
        let descriptor = FetchDescriptor<EmailAccount>(
            sortBy: [SortDescriptor(\.emailAddress)]
        )
        let accounts = (try? modelContext.fetch(descriptor)) ?? []
        let items = accounts.map { account -> [String: Any] in
            [
                "id": account.id.uuidString,
                "emailAddress": account.emailAddress,
                "provider": account.providerRaw,
                "isActive": account.isActive,
                "syncStatus": account.syncStatusRaw,
                "lastSyncAt": account.lastSyncAt.map { ISO8601DateFormatter().string(from: $0) } ?? NSNull(),
            ]
        }
        return jsonArrayResponse(items)
    }

    private func handleEmailMessages(query: [String: String]) -> String {
        let limit = Int(query["limit"] ?? "50") ?? 50
        let accountIDStr = query["account_id"]

        let predicate: Predicate<EmailMessage>
        if let accountIDStr, let accountID = UUID(uuidString: accountIDStr) {
            predicate = #Predicate { $0.accountID == accountID && !$0.isArchived }
        } else {
            predicate = #Predicate { !$0.isArchived }
        }

        var descriptor = FetchDescriptor<EmailMessage>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.receivedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        let messages = (try? modelContext.fetch(descriptor)) ?? []

        let items = messages.map { msg -> [String: Any] in
            [
                "id": msg.id.uuidString,
                "providerMessageID": msg.providerMessageID,
                "fromAddress": msg.fromAddress,
                "fromName": msg.fromName,
                "subject": msg.subject,
                "snippet": msg.snippet,
                "isRead": msg.isRead,
                "isStarred": msg.isStarred,
                "emailType": msg.emailTypeRaw,
                "receivedAt": ISO8601DateFormatter().string(from: msg.receivedAt),
            ]
        }
        return jsonArrayResponse(items)
    }

    private func handleEmailUnread() -> String {
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate { !$0.isRead && !$0.isArchived }
        )
        let count = (try? modelContext.fetchCount(descriptor)) ?? 0
        return httpResponse(status: 200, body: #"{"unreadCount":\#(count)}"#)
    }

    private func handleEmailSend(body: Data?) -> String {
        guard let body,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let toArr = json["to"] as? [String],
              let subject = json["subject"] as? String,
              let bodyText = json["body"] as? String else {
            return httpResponse(status: 400, body: #"{"error":"Invalid request. Expected: to (array), subject (string), body (string)"}"#)
        }

        // Find first active account
        let descriptor = FetchDescriptor<EmailAccount>(
            predicate: #Predicate { $0.isActive }
        )
        guard let account = (try? modelContext.fetch(descriptor))?.first,
              let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else {
            return httpResponse(status: 400, body: #"{"error":"No active email account available"}"#)
        }

        let provider: any EmailProviderProtocol = switch account.provider {
        case .gmail: GmailProvider()
        case .outlook: OutlookProvider()
        }

        let composeData = EmailComposeData(
            toAddresses: toArr,
            ccAddresses: json["cc"] as? [String] ?? [],
            bccAddresses: json["bcc"] as? [String] ?? [],
            subject: subject,
            bodyText: bodyText,
            bodyHTML: ""
        )

        // Extract values for Sendable closure before crossing isolation boundary
        let providerCopy: any EmailProviderProtocol = provider
        let tokenCopy = token
        let dataCopy = composeData

        Task { @Sendable in
            try? await providerCopy.send(accessToken: tokenCopy, data: dataCopy)
        }

        return httpResponse(status: 202, body: #"{"ok":true,"status":"queued"}"#)
    }

    private func jsonArrayResponse(_ items: [[String: Any]]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: items),
              let json = String(data: data, encoding: .utf8) else {
            return httpResponse(status: 500, body: #"{"error":"Serialization error"}"#)
        }
        return httpResponse(status: 200, body: json)
    }
}
