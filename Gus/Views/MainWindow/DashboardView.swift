import SwiftUI
import SwiftData
import AppKit

struct DashboardView: View {
    let modelContext: ModelContext
    @Bindable var weekVM: WeekViewModel
    @Bindable var projectsVM: ProjectsViewModel
    let planner: PlannerService
    let runner: RunnerService
    var agentScheduler: AgentScheduler?
    var dashboardVM: DashboardViewModel?
    var calendarService: CalendarService?
    var healthTracker: ProviderHealthTracker?
    var councilOrchestrator: CouncilOrchestrator?
    var costTrendingService: CostTrendingService?

    @State private var showingEditor = false
    @State private var batchCollapsed = false
    @State private var overrideDecision: CouncilDecision?
    @State private var overrideText: String = ""
    @Environment(\.openWindow) private var openWindow

    private let cardColumns = [
        GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CostSummaryWidget(costTrendingService: costTrendingService).padding(.horizontal, 16)

                // Calendar strip
                if let cal = calendarService, cal.isEnabled, !cal.todayEvents.isEmpty {
                    CalendarStripView(
                        events: cal.todayEvents,
                        freeHours: cal.freeHoursToday()
                    )
                }

                // Model Router health card
                if let ht = healthTracker {
                    ModelRouterDashboardCard(healthTracker: ht, modelContext: modelContext)
                        .padding(.horizontal, 16)
                }

                // Council decisions needing review
                if let council = councilOrchestrator {
                    let unreviewed = council.unreviewedDecisions()
                    if !unreviewed.isEmpty {
                        CouncilDecisionCard(
                            decisions: unreviewed,
                            onAccept: { decision in
                                var updated = decision
                                updated.reviewedAt = Date()
                                council.persistDecision(updated)
                            },
                            onOverride: { decision in
                                overrideDecision = decision
                                overrideText = ""
                            },
                            onViewDebate: { decision in
                                // Navigate to Task Chat → Council tab for this task
                                NotificationCenter.default.post(
                                    name: .openTaskChat,
                                    object: nil,
                                    userInfo: ["taskID": decision.taskID]
                                )
                            }
                        )
                        .padding(.horizontal, 16)
                    }
                }

                // Recently discovered personalities
                if let registry = agentScheduler?.personalityRegistry {
                    let recent = registry.recentlyDiscovered()
                    if !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("New Personalities (\(recent.count))", systemImage: "sparkles")
                                .font(.headline)
                            ForEach(recent, id: \.id) { personality in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(personality.name)
                                                .font(.subheadline.weight(.medium))
                                            Text("Discovered")
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(.blue.opacity(0.15), in: Capsule())
                                                .foregroundStyle(.blue)
                                        }
                                        Text(personality.mission)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Text("Confidence: \(Int(personality.confidence * 100))% · \(personality.usageCount) uses")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer()
                                    Button("Delete") {
                                        registry.retire(id: personality.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                .padding(8)
                                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding()
                        .background(.background, in: RoundedRectangle(cornerRadius: 12))
                        .shadow(radius: 1)
                        .padding(.horizontal, 16)
                    }
                }

                // Triage section
                if let vm = dashboardVM, !vm.triageItems.isEmpty {
                    triageSection(vm: vm)
                }

                // Overnight batch summary
                if let vm = dashboardVM, !vm.completedOvernight.isEmpty {
                    OvernightBatchSummary(
                        tasks: vm.completedOvernight,
                        onMarkAllReviewed: { vm.markAllReviewed() },
                        isCollapsed: $batchCollapsed
                    )
                }

                // Unblocked Today
                if let vm = dashboardVM, !vm.unblockedToday.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Unblocked Today", systemImage: "lock.open.fill")
                            .font(.headline)
                            .padding(.horizontal, 16)

                        ForEach(vm.unblockedToday, id: \.id) { task in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(task.title)
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                    if let since = task.waitingStateSince, let unblocked = task.unblockedAt {
                                        let duration = unblocked.timeIntervalSince(since)
                                        let days = Int(duration / 86400)
                                        Text("Blocked for \(days) day\(days == 1 ? "" : "s")")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                NotificationCenter.default.post(
                                    name: .openTaskChat,
                                    object: nil,
                                    userInfo: ["taskID": task.id]
                                )
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }

                // Divider between new sections and existing content
                if dashboardVM != nil {
                    Divider()
                        .padding(.horizontal, 16)
                }

                // Header
                HStack {
                    Text("Projects")
                        .font(.headline)
                    Spacer()
                    Button {
                        showingEditor = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .buttonStyle(.borderless)
                    .help("Add Project")
                }
                .padding(.horizontal, 16)
                .padding(.top, dashboardVM == nil ? 12 : 0)

                // Cards grid
                LazyVGrid(columns: cardColumns, spacing: 12) {
                    ForEach(projectsVM.projects.filter(\.isActive), id: \.id) { project in
                        projectCard(project)
                    }
                }
                .padding(.horizontal, 16)

                // Inactive projects (collapsed)
                let inactive = projectsVM.projects.filter { !$0.isActive }
                if !inactive.isEmpty {
                    DisclosureGroup("Inactive") {
                        LazyVGrid(columns: cardColumns, spacing: 12) {
                            ForEach(inactive, id: \.id) { project in
                                projectCard(project)
                                    .opacity(0.5)
                            }
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                }

                Divider()
                    .padding(.horizontal, 16)

                // 7-Day Plan
                weekPlanSection
            }
            .padding(.bottom, 12)
        }
        .onAppear {
            projectsVM.refresh()
            weekVM.refresh()
            planner.refresh()
            dashboardVM?.refresh()
        }
        .sheet(isPresented: $showingEditor) {
            ProjectEditorView(viewModel: projectsVM)
        }
        .sheet(item: $overrideDecision) { decision in
            councilOverrideSheet(decision: decision)
        }
    }

    // MARK: - Council Override Sheet

    private func councilOverrideSheet(decision: CouncilDecision) -> some View {
        VStack(spacing: 16) {
            Text("Override Council Decision")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("Task: \(decision.question)")
                    .font(.subheadline)
                    .lineLimit(2)
                Text("Council chose: \(decision.winningProposal) (\(String(format: "%.1f", decision.finalScore))/10)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("What should be done instead?")
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)

            TextEditor(text: $overrideText)
                .frame(height: 100)
                .border(Color.secondary.opacity(0.3))
                .font(.body)

            HStack {
                Button("Cancel") {
                    overrideDecision = nil
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Submit Override") {
                    guard !overrideText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    var updated = decision
                    updated.humanOverride = overrideText.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.reviewedAt = Date()
                    councilOrchestrator?.persistDecision(updated)
                    overrideDecision = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(overrideText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 450)
    }

    // MARK: - Triage Section

    private func triageSection(vm: DashboardViewModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(.orange)
                Text("\(vm.triageItems.count) items need attention")
                    .font(.caption.weight(.medium))
                Spacer()
            }
            .padding(.horizontal, 16)

            ForEach(vm.triageItems) { item in
                TriageItemRow(
                    item: item,
                    onReply: { openAgentChat(taskID: item.relatedTaskID) },
                    onOpenChat: { openAgentChat(taskID: item.relatedTaskID) },
                    onMarkReviewed: {
                        let tid = item.relatedTaskID
                        let descriptor = FetchDescriptor<ProjectTask>(predicate: #Predicate { $0.id == tid })
                        if let task = try? modelContext.fetch(descriptor).first {
                            vm.markReviewed(task: task)
                        }
                    },
                    onRetry: {
                        if let stepID = item.relatedStepID {
                            vm.retryStep(stepID: stepID)
                        }
                    },
                    onDismiss: {
                        if let stepID = item.relatedStepID {
                            vm.skipStep(stepID: stepID)
                        }
                    }
                )
                .padding(.horizontal, 16)
            }

            Divider()
                .padding(.horizontal, 16)
        }
    }

    private func openAgentChat(taskID: UUID) {
        NotificationCenter.default.post(
            name: .openTaskChat,
            object: nil,
            userInfo: ["taskID": taskID]
        )
    }

    // MARK: - Project Card

    private func projectCard(_ project: Project) -> some View {
        let progress = weekVM.projects.first { $0.id == project.id }
        let done = progress?.doneMinutes ?? 0
        let goal = progress?.goalMinutes ?? project.weeklyGoalMinutes
        let fraction = goal > 0 ? min(1.0, Double(done) / Double(goal)) : 0
        let hasProgress = done > 0 || goal > 0

        return ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 8) {
                // Icon + Name
                HStack(spacing: 8) {
                    ProjectIconView(project: project, size: 24)
                    Text(project.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }

                if hasProgress {
                    Spacer(minLength: 0)

                    // Progress text
                    Text(TimeFormatting.goalProgress(doneMinutes: done, goalMinutes: goal))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    // Progress bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(hex: project.colorHex).opacity(0.2))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(hex: project.colorHex))
                                .frame(width: geo.size.width * fraction)
                        }
                    }
                    .frame(height: 6)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: hasProgress ? 90 : 50)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(hex: project.colorHex).opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color(hex: project.colorHex).opacity(0.2), lineWidth: 1)
            )

            // Edit button — top right corner
            Button {
                openWindow(id: "tasks", value: project.id)
                AppActivation.showInDock()
            } label: {
                Image(systemName: "pencil")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(.ultraThinMaterial)
                    )
            }
            .buttonStyle(.borderless)
            .padding(6)
            .help("Edit project")
        }
        .contextMenu {
            Button {
                openWindow(id: "tasks", value: project.id)
                AppActivation.showInDock()
            } label: {
                Label("Open Project", systemImage: "pencil")
            }

            if let scheduler = agentScheduler {
                Divider()

                Menu("Run Tonight") {
                    Button {
                        scheduler.queueProjectForTonight(projectID: project.id, executionType: .agent)
                        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
                    } label: {
                        Label("Claude Code", systemImage: "sparkle")
                    }

                    Button {
                        scheduler.queueProjectForTonight(projectID: project.id, executionType: .shell)
                        NotificationCenter.default.post(name: .tonightQueueDidChange, object: nil)
                    } label: {
                        Label("Shell Command", systemImage: "terminal")
                    }
                }
            }
        }
    }

    // MARK: - 7-Day Plan

    private var weekPlanSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("7-Day Plan")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 8)

            HStack(alignment: .top, spacing: 6) {
                ForEach(planner.weekPlan) { day in
                    dayColumn(day)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private func dayColumn(_ day: DayPlan) -> some View {
        VStack(spacing: 4) {
            Text(day.dayLabel)
                .font(.caption.weight(day.isToday ? .bold : .regular))
                .foregroundStyle(day.isToday ? .primary : .secondary)

            if day.blocks.isEmpty {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.secondary.opacity(0.1))
                    .frame(height: 30)
                    .overlay(
                        Text("--")
                            .font(.caption2)
                            .foregroundStyle(.quaternary)
                    )
            } else {
                ForEach(day.blocks) { block in
                    blockCell(block, dayOffset: day.dayOffset)
                        .draggable(block.projectID.uuidString)
                }
            }

            let totalMin = day.blocks.reduce(0) { $0 + $1.durationMinutes }
            if totalMin > 0 {
                Text(TimeFormatting.duration(minutes: totalMin))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .dropDestination(for: String.self) { items, _ in
            guard let droppedIDString = items.first,
                  let droppedID = UUID(uuidString: droppedIDString) else { return false }

            // Build new ordering: move dropped block to end (or reorder within)
            var currentIDs = day.blocks.map(\.projectID)
            currentIDs.removeAll { $0 == droppedID }
            currentIDs.append(droppedID)
            planner.reorderBlocks(dayOffset: day.dayOffset, projectIDs: currentIDs)
            return true
        }
    }

    private func blockCell(_ block: PlannedBlock, dayOffset: Int) -> some View {
        let height = max(24, CGFloat(block.durationMinutes) / 60.0 * 50.0)
        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 1) {
                Text(block.projectName)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                Text("\(block.durationMinutes)m")
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: block.projectColorHex))
            )
            .foregroundStyle(.white)

            // X button to skip this block
            Button(action: {
                planner.skipBlock(dayOffset: dayOffset, projectID: block.projectID)
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 14, height: 14)
                    .background(
                        Circle()
                            .fill(Color.black.opacity(0.3))
                    )
            }
            .buttonStyle(.borderless)
            .offset(x: 2, y: -2)
        }
    }
}
