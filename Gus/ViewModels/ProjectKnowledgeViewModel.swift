import Foundation
import SwiftData
import AppKit
import os

/// Value type representing a past task's knowledge notes file.
struct TaskNoteItem: Identifiable {
    let id: UUID          // task.id
    let taskTitle: String
    let createdAt: Date
    let snippet: String   // first ~100 chars of the notes file
}

/// ViewModel for the Project Knowledge view.
///
/// Loads and edits the `.gus/gus.md` knowledge file, lists per-task
/// notes from `.gus/tasks/`, and manages the knowledge editor state.
///
/// File I/O for `.gus/` is handled inline — the former `KnowledgeFileManager`
/// was removed in favour of `ProjectIntelService` for intelligence queries.
@Observable
final class ProjectKnowledgeViewModel {

    // MARK: - State

    var knowledgeContent: String = ""
    var isEditing: Bool = false
    var editBuffer: String = ""
    var hasKnowledgeFile: Bool = false
    var taskNotes: [TaskNoteItem] = []
    var selectedTaskNoteID: UUID?
    var selectedTaskNoteContent: String?
    var hasLocalFolder: Bool = false
    var errorMessage: String?
    var isSaving: Bool = false

    // MARK: - Dependencies

    private let project: Project
    private let modelContext: ModelContext
    private let fm = FileManager.default
    private let logger = Logger(subsystem: "com.gus", category: "ProjectKnowledgeVM")

    // MARK: - Init

    init(project: Project, modelContext: ModelContext) {
        self.project = project
        self.modelContext = modelContext
    }

    // MARK: - Load

    @MainActor
    func load() {
        hasLocalFolder = !project.localFolderPath.isEmpty

        guard hasLocalFolder else {
            knowledgeContent = ""
            hasKnowledgeFile = false
            taskNotes = []
            return
        }

        // Load gus.md
        if let content = readGusKnowledge() {
            knowledgeContent = content
            hasKnowledgeFile = true
        } else {
            knowledgeContent = ""
            hasKnowledgeFile = false
        }

        // Load task notes
        loadTaskNotes()
    }

    // MARK: - Task Notes

    @MainActor
    private func loadTaskNotes() {
        let projectID = project.id
        let descriptor = FetchDescriptor<ProjectTask>(
            predicate: #Predicate { $0.project?.id == projectID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )

        guard let tasks = try? modelContext.fetch(descriptor) else {
            taskNotes = []
            return
        }

        var items: [TaskNoteItem] = []
        for task in tasks {
            if let notes = readTaskNotes(taskID: task.id) {
                let snippet = String(notes.prefix(100)).replacingOccurrences(of: "\n", with: " ")
                items.append(TaskNoteItem(
                    id: task.id,
                    taskTitle: task.title,
                    createdAt: task.createdAt,
                    snippet: snippet
                ))
            }
        }

        taskNotes = items
    }

    // MARK: - View Task Notes

    @MainActor
    func selectTaskNote(_ item: TaskNoteItem) {
        selectedTaskNoteID = item.id
        selectedTaskNoteContent = readTaskNotes(taskID: item.id)
    }

    @MainActor
    func clearTaskNoteSelection() {
        selectedTaskNoteID = nil
        selectedTaskNoteContent = nil
    }

    // MARK: - Edit Knowledge

    @MainActor
    func startEditing() {
        editBuffer = knowledgeContent
        isEditing = true
    }

    @MainActor
    func cancelEditing() {
        isEditing = false
        editBuffer = ""
    }

    @MainActor
    func saveKnowledge() {
        isSaving = true
        errorMessage = nil

        do {
            try writeGusKnowledge(content: editBuffer)
            knowledgeContent = editBuffer
            hasKnowledgeFile = true
            isEditing = false
            logger.info("Knowledge saved for project \(self.project.name)")
        } catch {
            errorMessage = error.localizedDescription
            logger.error("Failed to save knowledge: \(error.localizedDescription)")
        }

        isSaving = false
    }

    // MARK: - Create Initial Knowledge

    @MainActor
    func createKnowledgeFile() {
        let initial = "# \(project.name) — Project Knowledge\n\nAccumulated learnings from Gus tasks.\n"
        do {
            try writeGusKnowledge(content: initial)
            knowledgeContent = initial
            hasKnowledgeFile = true
            logger.info("Created initial gus.md for \(self.project.name)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Open in Finder

    func openInFinder() {
        let folderPath = project.localFolderPath
        guard !folderPath.isEmpty else { return }
        let gusPath = URL(fileURLWithPath: folderPath).appendingPathComponent(".gus")
        NSWorkspace.shared.open(gusPath)
    }

    // MARK: - File I/O Helpers

    private func gusDirectoryURL() -> URL? {
        let folderPath = project.localFolderPath
        guard !folderPath.isEmpty else { return nil }
        return URL(fileURLWithPath: folderPath).appendingPathComponent(".gus")
    }

    private func readGusKnowledge() -> String? {
        guard let gusDir = gusDirectoryURL() else { return nil }
        let path = gusDir.appendingPathComponent("gus.md")
        guard fm.fileExists(atPath: path.path) else { return nil }
        return try? String(contentsOf: path, encoding: .utf8)
    }

    private func writeGusKnowledge(content: String) throws {
        guard let gusDir = gusDirectoryURL() else {
            throw NSError(domain: "ProjectKnowledgeVM", code: 1, userInfo: [NSLocalizedDescriptionKey: "Project has no local folder path set"])
        }

        // Ensure .gus/ directory exists
        if !fm.fileExists(atPath: gusDir.path) {
            try fm.createDirectory(at: gusDir, withIntermediateDirectories: true)
        }

        let path = gusDir.appendingPathComponent("gus.md")
        try content.write(to: path, atomically: true, encoding: .utf8)
    }

    private func readTaskNotes(taskID: UUID) -> String? {
        guard let gusDir = gusDirectoryURL() else { return nil }
        let path = gusDir.appendingPathComponent("tasks/\(taskID.uuidString).md")
        guard fm.fileExists(atPath: path.path) else { return nil }
        return try? String(contentsOf: path, encoding: .utf8)
    }
}
