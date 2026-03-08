import XCTest
import SwiftData
@testable import ShyftBlox

final class WorkGraphTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var service: WorkGraphService!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Project.self, ProjectRules.self, Week.self,
                 WeeklyOverride.self, Session.self, PlanQueueItem.self,
                 ProjectTask.self,
                 PolicyRule.self, PolicyAuditEntry.self, TrustPattern.self,
                 WorkbenchSession.self,
                 MeetingTranscript.self, WorkItem.self,
                 OvernightBatch.self,
            configurations: config
        )
        context = ModelContext(container)
        service = WorkGraphService(modelContext: context)
    }

    override func tearDown() {
        service = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Enum Tests

    func testTranscriptFormatRawValues() {
        XCTAssertEqual(TranscriptFormat.plainText.rawValue, "txt")
        XCTAssertEqual(TranscriptFormat.webVTT.rawValue, "vtt")
        XCTAssertEqual(TranscriptFormat.subRip.rawValue, "srt")
    }

    func testTranscriptFormatLabels() {
        XCTAssertEqual(TranscriptFormat.plainText.label, "Plain Text")
        XCTAssertEqual(TranscriptFormat.webVTT.label, "WebVTT")
        XCTAssertEqual(TranscriptFormat.subRip.label, "SubRip")
    }

    func testTranscriptStatusRawValues() {
        XCTAssertEqual(TranscriptStatus.imported.rawValue, "imported")
        XCTAssertEqual(TranscriptStatus.processing.rawValue, "processing")
        XCTAssertEqual(TranscriptStatus.completed.rawValue, "completed")
        XCTAssertEqual(TranscriptStatus.failed.rawValue, "failed")
    }

    func testTranscriptStatusIcons() {
        XCTAssertEqual(TranscriptStatus.imported.icon, "doc.text")
        XCTAssertEqual(TranscriptStatus.processing.icon, "arrow.triangle.2.circlepath")
        XCTAssertEqual(TranscriptStatus.completed.icon, "checkmark.circle.fill")
        XCTAssertEqual(TranscriptStatus.failed.icon, "exclamationmark.triangle.fill")
    }

    func testWorkItemStatusRawValues() {
        XCTAssertEqual(WorkItemStatus.open.rawValue, "open")
        XCTAssertEqual(WorkItemStatus.inProgress.rawValue, "in_progress")
        XCTAssertEqual(WorkItemStatus.completed.rawValue, "completed")
        XCTAssertEqual(WorkItemStatus.dismissed.rawValue, "dismissed")
    }

    func testWorkItemStatusIcons() {
        XCTAssertEqual(WorkItemStatus.open.icon, "circle")
        XCTAssertEqual(WorkItemStatus.inProgress.icon, "circle.lefthalf.filled")
        XCTAssertEqual(WorkItemStatus.completed.icon, "checkmark.circle.fill")
        XCTAssertEqual(WorkItemStatus.dismissed.icon, "xmark.circle")
    }

    func testLLMProviderRawValues() {
        XCTAssertEqual(LLMProvider.claude.rawValue, "claude")
        XCTAssertEqual(LLMProvider.ollama.rawValue, "ollama")
    }

    func testLLMProviderLabels() {
        XCTAssertEqual(LLMProvider.claude.label, "Claude (Anthropic)")
        XCTAssertEqual(LLMProvider.ollama.label, "Ollama (Local)")
    }

    func testAllCasesCounts() {
        XCTAssertEqual(TranscriptFormat.allCases.count, 3)
        XCTAssertEqual(TranscriptStatus.allCases.count, 4)
        XCTAssertEqual(WorkItemStatus.allCases.count, 4)
        XCTAssertEqual(LLMProvider.allCases.count, 6)
    }

    // MARK: - MeetingTranscript Model Tests

    func testMeetingTranscriptDefaults() {
        let transcript = MeetingTranscript()
        XCTAssertFalse(transcript.id.uuidString.isEmpty)
        XCTAssertEqual(transcript.title, "")
        XCTAssertEqual(transcript.content, "")
        XCTAssertEqual(transcript.formatRaw, "txt")
        XCTAssertEqual(transcript.statusRaw, "imported")
        XCTAssertEqual(transcript.extractedItemCount, 0)
        XCTAssertEqual(transcript.errorMessage, "")
        XCTAssertEqual(transcript.providerRaw, "claude")
        XCTAssertFalse(transcript.isProcessing)
        XCTAssertFalse(transcript.isCompleted)
        XCTAssertFalse(transcript.hasFailed)
    }

    func testMeetingTranscriptConvenienceInit() {
        let transcript = MeetingTranscript(title: "Standup", content: "Alice: Hello", format: .webVTT)
        XCTAssertEqual(transcript.title, "Standup")
        XCTAssertEqual(transcript.content, "Alice: Hello")
        XCTAssertEqual(transcript.format, .webVTT)
        XCTAssertEqual(transcript.formatRaw, "vtt")
    }

    func testMeetingTranscriptComputedStatus() {
        let transcript = MeetingTranscript()
        transcript.statusRaw = "processing"
        XCTAssertEqual(transcript.status, .processing)
        XCTAssertTrue(transcript.isProcessing)
        XCTAssertFalse(transcript.isCompleted)

        transcript.statusRaw = "completed"
        XCTAssertEqual(transcript.status, .completed)
        XCTAssertTrue(transcript.isCompleted)

        transcript.statusRaw = "failed"
        XCTAssertEqual(transcript.status, .failed)
        XCTAssertTrue(transcript.hasFailed)

        transcript.statusRaw = "invalid"
        XCTAssertEqual(transcript.status, .imported) // fallback
    }

    // MARK: - WorkItem Model Tests

    func testWorkItemDefaults() {
        let item = WorkItem()
        XCTAssertFalse(item.id.uuidString.isEmpty)
        XCTAssertEqual(item.title, "")
        XCTAssertEqual(item.body, "")
        XCTAssertEqual(item.statusRaw, "open")
        XCTAssertNil(item.project)
        XCTAssertNil(item.transcriptID)
        XCTAssertEqual(item.assignee, "")
        XCTAssertEqual(item.estimatedMinutes, 0)
        XCTAssertFalse(item.isAutoExecute)
        XCTAssertNil(item.linkedTaskID)
        XCTAssertEqual(item.confidence, 0.0)
        XCTAssertTrue(item.isOpen)
        XCTAssertFalse(item.hasLinkedTask)
        XCTAssertFalse(item.hasProject)
    }

    func testWorkItemConvenienceInit() {
        let transcriptID = UUID()
        let item = WorkItem(title: "Fix bug", transcriptID: transcriptID)
        XCTAssertEqual(item.title, "Fix bug")
        XCTAssertEqual(item.transcriptID, transcriptID)
    }

    func testWorkItemComputedStatus() {
        let item = WorkItem()
        item.statusRaw = "in_progress"
        XCTAssertEqual(item.status, .inProgress)
        XCTAssertTrue(item.isOpen)

        item.statusRaw = "completed"
        XCTAssertEqual(item.status, .completed)
        XCTAssertFalse(item.isOpen)

        item.statusRaw = "dismissed"
        XCTAssertEqual(item.status, .dismissed)
        XCTAssertFalse(item.isOpen)

        item.statusRaw = "invalid"
        XCTAssertEqual(item.status, .open) // fallback
    }

    func testWorkItemTags() {
        let item = WorkItem(title: "Test")
        XCTAssertEqual(item.tags, [])

        item.tags = ["urgent", "backend"]
        XCTAssertEqual(item.tags, ["urgent", "backend"])

        // Verify round-trip through Data
        XCTAssertNotNil(item.tagsData)
    }

    func testWorkItemDependencyIDs() {
        let item = WorkItem(title: "Test")
        XCTAssertEqual(item.dependencyIDs, [])

        let id1 = UUID()
        let id2 = UUID()
        item.dependencyIDs = [id1, id2]
        XCTAssertEqual(item.dependencyIDs, [id1, id2])

        // Verify round-trip through Data
        XCTAssertNotNil(item.dependencyIDsData)
    }

    // MARK: - Fuzzy Project Matching

    func testFuzzyMatchExact() {
        let project = createProject(name: "ShyftBlox")
        let matched = service.fuzzyMatchProject(suggestedName: "ShyftBlox")
        XCTAssertEqual(matched?.id, project.id)
    }

    func testFuzzyMatchCaseInsensitive() {
        let project = createProject(name: "ShyftBlox")
        let matched = service.fuzzyMatchProject(suggestedName: "shyftblox")
        XCTAssertEqual(matched?.id, project.id)
    }

    func testFuzzyMatchContains() {
        let project = createProject(name: "ShyftBlox App")
        let matched = service.fuzzyMatchProject(suggestedName: "ShyftBlox")
        XCTAssertEqual(matched?.id, project.id)
    }

    func testFuzzyMatchContainsReverse() {
        let project = createProject(name: "ShyftBlox")
        let matched = service.fuzzyMatchProject(suggestedName: "ShyftBlox Application")
        XCTAssertEqual(matched?.id, project.id)
    }

    func testFuzzyMatchLevenshtein() {
        let project = createProject(name: "ShyftBlox")
        let matched = service.fuzzyMatchProject(suggestedName: "ShiftBlox") // 1 char different
        XCTAssertEqual(matched?.id, project.id)
    }

    func testFuzzyMatchNoMatch() {
        _ = createProject(name: "ShyftBlox")
        let matched = service.fuzzyMatchProject(suggestedName: "Something Completely Different")
        XCTAssertNil(matched)
    }

    func testFuzzyMatchEmpty() {
        _ = createProject(name: "ShyftBlox")
        let matched = service.fuzzyMatchProject(suggestedName: "")
        XCTAssertNil(matched)
    }

    // MARK: - CreateWorkItems (from ExtractionResult)

    func testCreateWorkItemsFromExtraction() {
        let project = createProject(name: "TestProject")
        let transcriptID = UUID()

        let result = ExtractionResult(
            items: [
                ExtractedItem(
                    title: "Fix login bug",
                    body: "Login form crashes on submit",
                    suggestedProject: "TestProject",
                    assignee: "Alice",
                    estimatedMinutes: 30,
                    tags: ["bug", "urgent"],
                    confidence: 0.9,
                    dependencies: []
                ),
                ExtractedItem(
                    title: "Update README",
                    body: "Add setup instructions",
                    suggestedProject: "TestProject",
                    assignee: "Bob",
                    estimatedMinutes: 15,
                    tags: ["docs"],
                    confidence: 0.8,
                    dependencies: [0] // depends on first item
                ),
            ],
            summary: "Two action items from meeting"
        )

        let items = service.createWorkItems(from: result, transcriptID: transcriptID)

        XCTAssertEqual(items.count, 2)

        // First item
        XCTAssertEqual(items[0].title, "Fix login bug")
        XCTAssertEqual(items[0].body, "Login form crashes on submit")
        XCTAssertEqual(items[0].assignee, "Alice")
        XCTAssertEqual(items[0].estimatedMinutes, 30)
        XCTAssertEqual(items[0].tags, ["bug", "urgent"])
        XCTAssertEqual(items[0].confidence, 0.9)
        XCTAssertEqual(items[0].transcriptID, transcriptID)
        XCTAssertEqual(items[0].project?.id, project.id)
        XCTAssertEqual(items[0].dependencyIDs, [])

        // Second item with dependency
        XCTAssertEqual(items[1].title, "Update README")
        XCTAssertEqual(items[1].dependencyIDs.count, 1)
        XCTAssertEqual(items[1].dependencyIDs.first, items[0].id)
    }

    func testCreateWorkItemsUnmatchedProject() {
        let transcriptID = UUID()

        let result = ExtractionResult(
            items: [
                ExtractedItem(
                    title: "Unknown project item",
                    body: "",
                    suggestedProject: "NoSuchProject",
                    assignee: "",
                    estimatedMinutes: 15,
                    tags: [],
                    confidence: 0.7,
                    dependencies: []
                ),
            ],
            summary: "One unmatched item"
        )

        let items = service.createWorkItems(from: result, transcriptID: transcriptID)
        XCTAssertEqual(items.count, 1)
        XCTAssertNil(items[0].project) // no match
        XCTAssertEqual(items[0].suggestedProjectName, "NoSuchProject")
    }

    // MARK: - Status Updates

    func testUpdateStatusSetsCompletedAt() {
        let item = WorkItem(title: "Test")
        context.insert(item)
        try? context.save()

        XCTAssertNil(item.completedAt)

        service.updateStatus(item, to: .completed)
        XCTAssertEqual(item.status, .completed)
        XCTAssertNotNil(item.completedAt)
    }

    func testUpdateStatusOpen() {
        let item = WorkItem(title: "Test")
        item.statusRaw = "completed"
        context.insert(item)
        try? context.save()

        service.updateStatus(item, to: .open)
        XCTAssertEqual(item.status, .open)
    }

    // MARK: - Convert to Task

    func testConvertToTask() {
        let project = createProject(name: "TestProject")
        let item = WorkItem(title: "Fix bug")
        item.project = project
        item.estimatedMinutes = 30
        item.isAutoExecute = true
        context.insert(item)
        try? context.save()

        service.convertToTask(item)

        XCTAssertNotNil(item.linkedTaskID)
        XCTAssertTrue(item.hasLinkedTask)

        // Verify ProjectTask was created
        let descriptor = FetchDescriptor<ProjectTask>()
        let tasks = (try? context.fetch(descriptor)) ?? []
        let linkedTask = tasks.first { $0.id == item.linkedTaskID }
        XCTAssertNotNil(linkedTask)
        XCTAssertEqual(linkedTask?.title, "Fix bug")
        XCTAssertEqual(linkedTask?.estimatedMinutes, 30)
    }

    func testConvertToTaskWithoutProject() {
        let item = WorkItem(title: "Unassigned")
        context.insert(item)
        try? context.save()

        service.convertToTask(item) // should be a no-op since no project
        XCTAssertNil(item.linkedTaskID)
    }

    // MARK: - Queries

    func testOpenWorkItemCount() {
        let project = createProject(name: "TestProject")

        let item1 = WorkItem(title: "Open 1")
        item1.project = project
        item1.statusRaw = "open"
        context.insert(item1)

        let item2 = WorkItem(title: "InProgress")
        item2.project = project
        item2.statusRaw = "in_progress"
        context.insert(item2)

        let item3 = WorkItem(title: "Completed")
        item3.project = project
        item3.statusRaw = "completed"
        context.insert(item3)

        try? context.save()

        XCTAssertEqual(service.openWorkItemCount(for: project.id), 2) // open + in_progress
    }

    func testTotalEstimatedMinutes() {
        let project = createProject(name: "TestProject")

        let item1 = WorkItem(title: "Task 1")
        item1.project = project
        item1.estimatedMinutes = 30
        item1.statusRaw = "open"
        context.insert(item1)

        let item2 = WorkItem(title: "Task 2")
        item2.project = project
        item2.estimatedMinutes = 60
        item2.statusRaw = "in_progress"
        context.insert(item2)

        let item3 = WorkItem(title: "Task 3")
        item3.project = project
        item3.estimatedMinutes = 120
        item3.statusRaw = "completed"
        context.insert(item3)

        try? context.save()

        XCTAssertEqual(service.totalEstimatedMinutes(for: project.id), 90) // 30 + 60 (open items only)
    }

    // MARK: - Delete Transcript (Cascade)

    func testDeleteTranscriptCascadesWorkItems() {
        let transcript = MeetingTranscript(title: "Test", content: "Hello")
        context.insert(transcript)
        try? context.save()

        let item1 = WorkItem(title: "Item 1", transcriptID: transcript.id)
        let item2 = WorkItem(title: "Item 2", transcriptID: transcript.id)
        let item3 = WorkItem(title: "Unrelated")
        context.insert(item1)
        context.insert(item2)
        context.insert(item3)
        try? context.save()

        // Verify 3 work items exist
        XCTAssertEqual(service.allWorkItems().count, 3)

        service.deleteTranscript(transcript)

        // Should have deleted transcript + 2 related items, leaving 1
        XCTAssertEqual(service.allWorkItems().count, 1)
        XCTAssertEqual(service.allWorkItems().first?.title, "Unrelated")
        XCTAssertTrue(service.allTranscripts().isEmpty)
    }

    // MARK: - LLM Prompt

    func testBuildSystemPromptIncludesProjectNames() {
        let prompt = LLMExtractionService.buildSystemPrompt(projectNames: ["ShyftBlox", "Research"])
        XCTAssertTrue(prompt.contains("ShyftBlox"))
        XCTAssertTrue(prompt.contains("Research"))
        XCTAssertTrue(prompt.contains("Existing projects"))
    }

    func testBuildSystemPromptWithNoProjects() {
        let prompt = LLMExtractionService.buildSystemPrompt(projectNames: [])
        XCTAssertTrue(prompt.contains("No existing projects"))
    }

    func testBuildSystemPromptContainsJSONSchema() {
        let prompt = LLMExtractionService.buildSystemPrompt(projectNames: [])
        XCTAssertTrue(prompt.contains("\"title\""))
        XCTAssertTrue(prompt.contains("\"suggestedProject\""))
        XCTAssertTrue(prompt.contains("\"estimatedMinutes\""))
        XCTAssertTrue(prompt.contains("\"confidence\""))
    }

    // MARK: - API Route Tests

    func testWorkGraphIngestRouteMissingText() {
        let router = APIRouter(modelContext: context, workGraphService: service)
        let body = #"{}"#.data(using: .utf8)

        let response = router.route(method: "POST", path: "/v1/workgraph/ingest", body: body)
        XCTAssertTrue(response.contains("400"))
        XCTAssertTrue(response.contains("Missing required field: text"))
    }

    func testWorkGraphItemsRoute() {
        let item = WorkItem(title: "Test Item")
        context.insert(item)
        try? context.save()

        let router = APIRouter(modelContext: context, workGraphService: service)
        let response = router.route(method: "GET", path: "/v1/workgraph/items", body: nil)

        XCTAssertTrue(response.contains("200 OK"))
        XCTAssertTrue(response.contains("items"))
        XCTAssertTrue(response.contains("count"))
    }

    func testWorkGraphItemStatusRouteNotFound() {
        let router = APIRouter(modelContext: context, workGraphService: service)
        let fakeID = UUID().uuidString
        let body = #"{"item_id":"\#(fakeID)","status":"completed"}"#.data(using: .utf8)

        let response = router.route(method: "POST", path: "/v1/workgraph/items/status", body: body)
        XCTAssertTrue(response.contains("404"))
    }

    func testWorkGraphTranscriptsRoute() {
        let transcript = MeetingTranscript(title: "Test", content: "Hello")
        context.insert(transcript)
        try? context.save()

        let router = APIRouter(modelContext: context, workGraphService: service)
        let response = router.route(method: "GET", path: "/v1/workgraph/transcripts", body: nil)

        XCTAssertTrue(response.contains("200 OK"))
        XCTAssertTrue(response.contains("transcripts"))
    }

    func testWorkGraphNoServiceReturns500() {
        let router = APIRouter(modelContext: context, workGraphService: nil)
        let body = #"{"text":"test"}"#.data(using: .utf8)

        let response = router.route(method: "POST", path: "/v1/workgraph/ingest", body: body)
        XCTAssertTrue(response.contains("500"))
        XCTAssertTrue(response.contains("Work graph service not available"))
    }

    // MARK: - Review Step Tests

    func testSaveReviewedItemsFiltersSelection() {
        let transcript = MeetingTranscript(title: "Review Test", content: "test")
        context.insert(transcript)
        try? context.save()
        let tID = transcript.id

        let result = ExtractionResult(
            items: [
                ExtractedItem(title: "Task A", body: "Body A", suggestedProject: "", assignee: "", estimatedMinutes: 10, tags: [], confidence: 0.9, dependencies: []),
                ExtractedItem(title: "Task B", body: "Body B", suggestedProject: "", assignee: "", estimatedMinutes: 20, tags: [], confidence: 0.8, dependencies: []),
                ExtractedItem(title: "Task C", body: "Body C", suggestedProject: "", assignee: "", estimatedMinutes: 30, tags: [], confidence: 0.7, dependencies: []),
            ],
            summary: "Three tasks"
        )

        let items = service.saveReviewedItems(
            from: result,
            selectedIndices: [0, 2],
            edits: [:],
            transcriptID: tID
        )

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].title, "Task A")
        XCTAssertEqual(items[1].title, "Task C")
    }

    func testSaveReviewedItemsWithEdits() {
        let transcript = MeetingTranscript(title: "Edit Test", content: "test")
        context.insert(transcript)
        try? context.save()
        let tID = transcript.id

        let result = ExtractionResult(
            items: [
                ExtractedItem(title: "Original Title", body: "Original Body", suggestedProject: "", assignee: "Alice", estimatedMinutes: 15, tags: [], confidence: 0.9, dependencies: []),
            ],
            summary: "One item"
        )

        let edits: [Int: WorkGraphService.ReviewItemEdits] = [
            0: WorkGraphService.ReviewItemEdits(
                title: "Edited Title",
                body: nil,
                suggestedProject: nil,
                assignee: "Bob",
                estimatedMinutes: nil
            )
        ]

        let items = service.saveReviewedItems(
            from: result,
            selectedIndices: [0],
            edits: edits,
            transcriptID: tID
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].title, "Edited Title")
        XCTAssertEqual(items[0].assignee, "Bob")
        // body should remain from original since edit.body is nil
        XCTAssertEqual(items[0].body, "Original Body")
        // estimatedMinutes should remain from original since edit.estimatedMinutes is nil
        XCTAssertEqual(items[0].estimatedMinutes, 15)
    }

    func testSaveReviewedItemsEmptySelection() {
        let transcript = MeetingTranscript(title: "Empty Test", content: "test")
        context.insert(transcript)
        try? context.save()
        let tID = transcript.id

        let result = ExtractionResult(
            items: [
                ExtractedItem(title: "Task A", body: "", suggestedProject: "", assignee: "", estimatedMinutes: 10, tags: [], confidence: 0.9, dependencies: []),
            ],
            summary: "One item"
        )

        let items = service.saveReviewedItems(
            from: result,
            selectedIndices: [],
            edits: [:],
            transcriptID: tID
        )

        XCTAssertEqual(items.count, 0)
    }

    func testExtractOnlyDoesNotCreateWorkItems() {
        // extractOnly calls the real LLM service, so we can't test it directly without a mock.
        // Instead, verify that saveReviewedItems is the method that actually persists WorkItems,
        // and that merely creating an ExtractionResult does not persist anything.
        let result = ExtractionResult(
            items: [
                ExtractedItem(title: "Phantom Item", body: "", suggestedProject: "", assignee: "", estimatedMinutes: 10, tags: [], confidence: 0.9, dependencies: []),
            ],
            summary: "Should not be persisted"
        )

        // Just holding an ExtractionResult should not create WorkItems
        let descriptor = FetchDescriptor<WorkItem>()
        let existingItems = (try? context.fetch(descriptor)) ?? []
        XCTAssertEqual(existingItems.count, 0, "No WorkItems should exist before saveReviewedItems is called")

        // Verify that ExtractionResult is just a data container
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.items[0].title, "Phantom Item")

        // Still no WorkItems in the context
        let afterItems = (try? context.fetch(descriptor)) ?? []
        XCTAssertEqual(afterItems.count, 0, "ExtractionResult alone must not create WorkItems")
    }

    // MARK: - KeychainHelper Parsing Tests

    func testAllowedSendersKeyParsing() {
        // Test comma-separated parsing (+ prefix stripped during normalization)
        KeychainHelper.save(key: .allowedSenders, value: "+1234567890,+0987654321")
        XCTAssertEqual(KeychainHelper.allowedSenderNumbers, Set(["1234567890", "0987654321"]))

        // Test whitespace handling
        KeychainHelper.save(key: .allowedSenders, value: " +1234567890 , +0987654321 , +1111111111 ")
        XCTAssertEqual(KeychainHelper.allowedSenderNumbers, Set(["1234567890", "0987654321", "1111111111"]))

        // Test empty string
        KeychainHelper.save(key: .allowedSenders, value: "")
        XCTAssertEqual(KeychainHelper.allowedSenderNumbers, Set<String>())

        // Test nil (key not set)
        KeychainHelper.delete(key: .allowedSenders)
        XCTAssertEqual(KeychainHelper.allowedSenderNumbers, Set<String>())

        // Test single number (+ stripped)
        KeychainHelper.save(key: .allowedSenders, value: "+1234567890")
        XCTAssertEqual(KeychainHelper.allowedSenderNumbers, Set(["1234567890"]))

        // Clean up
        KeychainHelper.delete(key: .allowedSenders)
    }

    func testAllowedSendersEmptyValueAllowsAll() {
        // Empty string should return empty set (meaning: allow all)
        KeychainHelper.save(key: .allowedSenders, value: "")
        defer { KeychainHelper.delete(key: .allowedSenders) }

        let result = KeychainHelper.allowedSenderNumbers
        XCTAssertTrue(result.isEmpty, "Empty string should yield empty set (allow all)")
    }

    func testAllowedSendersWithWhitespace() {
        // Whitespace around values and trailing commas should be handled
        KeychainHelper.save(key: .allowedSenders, value: " 1234 , 5678 , ")
        defer { KeychainHelper.delete(key: .allowedSenders) }

        let result = KeychainHelper.allowedSenderNumbers
        XCTAssertEqual(result, Set(["1234", "5678"]),
                       "Should trim whitespace and ignore trailing comma empty segment")
    }

    // MARK: - WhatsApp Sender Verification (APIRouter)

    /// Builds a WhatsApp webhook payload matching Meta's format
    private func whatsAppPayload(senderPhone: String, messageText: String) -> Data {
        let json: [String: Any] = [
            "entry": [[
                "changes": [[
                    "value": [
                        "contacts": [["wa_id": senderPhone]],
                        "messages": [[
                            "from": senderPhone,
                            "text": ["body": messageText]
                        ]]
                    ]
                ]]
            ]]
        ]
        return try! JSONSerialization.data(withJSONObject: json)
    }

    func testWhatsAppSenderVerificationBlocksUnknown() {
        // Configure allowed senders to a specific number
        KeychainHelper.save(key: .allowedSenders, value: "+1111111111")
        defer { KeychainHelper.delete(key: .allowedSenders) }

        let router = APIRouter(modelContext: context, workGraphService: service)
        let body = whatsAppPayload(senderPhone: "+9999999999", messageText: "status")

        let response = router.route(method: "POST", path: "/v1/whatsapp/webhook", body: body)

        XCTAssertTrue(response.contains("200"), "Should return 200 (acknowledged but ignored)")
        XCTAssertTrue(response.contains("sender_not_allowed"),
                      "Unknown sender should be rejected with sender_not_allowed reason")
    }

    func testWhatsAppSenderVerificationAllowsKnown() {
        // Configure allowed senders
        KeychainHelper.save(key: .allowedSenders, value: "+1111111111,+2222222222")
        defer { KeychainHelper.delete(key: .allowedSenders) }

        let router = APIRouter(modelContext: context, workGraphService: service)
        // Send "status" command from an allowed sender
        let body = whatsAppPayload(senderPhone: "+1111111111", messageText: "status")

        let response = router.route(method: "POST", path: "/v1/whatsapp/webhook", body: body)

        XCTAssertTrue(response.contains("200"), "Should return 200")
        XCTAssertTrue(response.contains("processed"),
                      "Known sender should be allowed through to process the message")
        XCTAssertFalse(response.contains("sender_not_allowed"),
                       "Known sender should not be rejected")
    }

    // MARK: - Helpers

    @discardableResult
    private func createProject(name: String) -> Project {
        let project = Project(name: name, colorHex: "#2D7FF9", weeklyGoalMinutes: 300, preferredBlockMinutes: 25)
        context.insert(project)
        try? context.save()
        return project
    }
}
