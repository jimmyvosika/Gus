import Foundation
import SwiftData
import Combine

@Observable
final class RunnerService {
    private(set) var state: RunnerState = .idle
    private let modelContext: ModelContext

    // Tracking for session logging
    private var blockStartedAt: Date?
    private var totalPausedSeconds: Int = 0
    private var pauseStartedAt: Date?
    private var currentProject: Project?

    // Timer
    private var timer: AnyCancellable?
    private var targetEnd: Date?

    // Alerts
    private(set) var fiveMinuteWarningFired = false
    private(set) var blockCompleted = false

    // Quick note for current block
    var currentNote: String = ""

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Actions

    func start(project: Project, durationMinutes: Int) {
        guard state.isIdle else { return }

        let remaining = durationMinutes * 60
        blockStartedAt = Date()
        totalPausedSeconds = 0
        pauseStartedAt = nil
        currentProject = project
        fiveMinuteWarningFired = false
        blockCompleted = false
        currentNote = ""

        targetEnd = Date().addingTimeInterval(TimeInterval(remaining))
        state = .running(
            projectID: project.id,
            startedAt: Date(),
            remainingSeconds: remaining
        )
        startTimer()
    }

    func pause() {
        guard case .running(let projectID, _, let remaining) = state else { return }
        stopTimer()
        pauseStartedAt = Date()

        // Compute actual remaining from target end
        let actualRemaining = max(0, Int(targetEnd?.timeIntervalSinceNow ?? Double(remaining)))
        state = .paused(projectID: projectID, remainingSeconds: actualRemaining)
    }

    func resume() {
        guard case .paused(let projectID, let remaining) = state else { return }

        // Track paused duration
        if let pauseStart = pauseStartedAt {
            totalPausedSeconds += Int(Date().timeIntervalSince(pauseStart))
            pauseStartedAt = nil
        }

        targetEnd = Date().addingTimeInterval(TimeInterval(remaining))
        state = .running(
            projectID: projectID,
            startedAt: blockStartedAt ?? Date(),
            remainingSeconds: remaining
        )
        startTimer()
    }

    func extend(minutes: Int) {
        let additionalSeconds = minutes * 60

        switch state {
        case .running(let projectID, let startedAt, _):
            targetEnd = targetEnd?.addingTimeInterval(TimeInterval(additionalSeconds))
            let newRemaining = max(0, Int(targetEnd?.timeIntervalSinceNow ?? 0))
            blockCompleted = false
            state = .running(projectID: projectID, startedAt: startedAt, remainingSeconds: newRemaining)

        case .paused(let projectID, let remaining):
            let newRemaining = remaining + additionalSeconds
            blockCompleted = false
            state = .paused(projectID: projectID, remainingSeconds: newRemaining)

        case .idle:
            break
        }
    }

    func finish() {
        guard let project = currentProject, let startedAt = blockStartedAt else {
            state = .idle
            return
        }

        // Account for any ongoing pause
        if let pauseStart = pauseStartedAt {
            totalPausedSeconds += Int(Date().timeIntervalSince(pauseStart))
            pauseStartedAt = nil
        }

        stopTimer()

        let endTime = Date()
        let totalElapsed = Int(endTime.timeIntervalSince(startedAt))
        let activeSeconds = max(0, totalElapsed - totalPausedSeconds)

        let session = Session(
            project: project,
            startTimestamp: startedAt,
            endTimestamp: endTime,
            activeSeconds: activeSeconds,
            pausedSeconds: totalPausedSeconds,
            note: currentNote.isEmpty ? nil : currentNote
        )
        modelContext.insert(session)
        try? modelContext.save()

        // Reset
        currentProject = nil
        blockStartedAt = nil
        totalPausedSeconds = 0
        targetEnd = nil
        fiveMinuteWarningFired = false
        blockCompleted = false
        currentNote = ""
        state = .idle
    }

    /// Cancel the current block without logging a session
    func cancel() {
        stopTimer()
        currentProject = nil
        blockStartedAt = nil
        totalPausedSeconds = 0
        pauseStartedAt = nil
        targetEnd = nil
        fiveMinuteWarningFired = false
        blockCompleted = false
        currentNote = ""
        state = .idle
    }

    /// Finish current and start new project
    func switchTo(project: Project, durationMinutes: Int) {
        if !state.isIdle {
            finish()
        }
        start(project: project, durationMinutes: durationMinutes)
    }

    // MARK: - Timer

    private func startTimer() {
        timer = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.tick()
            }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        guard case .running(let projectID, let startedAt, _) = state,
              let end = targetEnd else { return }

        let remaining = max(0, Int(end.timeIntervalSinceNow))

        // 5-minute warning
        if remaining <= 300 && remaining > 0 && !fiveMinuteWarningFired {
            fiveMinuteWarningFired = true
        }

        // Block completed
        if remaining <= 0 && !blockCompleted {
            blockCompleted = true
            stopTimer()
        }

        state = .running(projectID: projectID, startedAt: startedAt, remainingSeconds: remaining)
    }
}
