import Foundation
import SwiftData
import AppKit

/// ViewModel for the Workbench tab. Manages session list state
/// and delegates lifecycle operations to WorkbenchManager.
@Observable
final class WorkbenchViewModel {
    private let modelContext: ModelContext
    let workbenchManager: WorkbenchManager

    // MARK: - Data

    private(set) var sessions: [WorkbenchSession] = []
    private(set) var activeSessions: [WorkbenchSession] = []
    private(set) var recentSessions: [WorkbenchSession] = []

    // MARK: - New Session Form State

    var newCommand: String = ""
    var newWorkingDirectory: String = ""
    var newLabel: String = ""
    var selectedProjectID: UUID? = nil
    var showingNewSessionSheet: Bool = false

    // MARK: - Log Viewer State

    var selectedSessionID: UUID? = nil
    var showingLogViewer: Bool = false

    // MARK: - Init

    init(modelContext: ModelContext, workbenchManager: WorkbenchManager) {
        self.modelContext = modelContext
        self.workbenchManager = workbenchManager
    }

    // MARK: - Computed

    var tmuxAvailable: Bool {
        workbenchManager.tmuxAvailable
    }

    var activeSessionCount: Int {
        activeSessions.count
    }

    var selectedSession: WorkbenchSession? {
        guard let id = selectedSessionID else { return nil }
        return sessions.first { $0.id == id }
    }

    var availableProjects: [Project] {
        let descriptor = FetchDescriptor<Project>(
            predicate: #Predicate { $0.isActive && !$0.isArchived },
            sortBy: [SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Actions

    func refresh() {
        sessions = workbenchManager.allSessions()
        activeSessions = sessions.filter { $0.isActive }
        recentSessions = sessions.filter { !$0.isActive }
    }

    func startSession() {
        guard !newCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let cwd = newWorkingDirectory.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.path
            : newWorkingDirectory

        workbenchManager.startSession(
            command: newCommand,
            workingDirectory: cwd,
            projectID: selectedProjectID,
            label: newLabel
        )

        // Reset form
        newCommand = ""
        newWorkingDirectory = ""
        newLabel = ""
        selectedProjectID = nil
        showingNewSessionSheet = false

        refresh()
    }

    func stopSession(_ session: WorkbenchSession) {
        workbenchManager.stopSession(id: session.id)
        refresh()
    }

    func deleteSession(_ session: WorkbenchSession) {
        workbenchManager.cleanup(id: session.id)
        if selectedSessionID == session.id {
            selectedSessionID = nil
            showingLogViewer = false
        }
        refresh()
    }

    func sendInput(_ text: String, to session: WorkbenchSession) {
        workbenchManager.sendInput(id: session.id, text: text)
    }

    func selectSession(_ session: WorkbenchSession) {
        selectedSessionID = session.id
        showingLogViewer = true
    }

    // MARK: - Folder Picker

    func pickWorkingDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Select working directory for workbench session"

        if panel.runModal() == .OK, let url = panel.url {
            newWorkingDirectory = url.path
        }
    }
}
