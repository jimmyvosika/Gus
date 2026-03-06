import SwiftUI
import SwiftData
import AppKit

struct DashboardView: View {
    let modelContext: ModelContext
    @Bindable var weekVM: WeekViewModel
    @Bindable var projectsVM: ProjectsViewModel
    let planner: PlannerService
    let runner: RunnerService

    @State private var showingEditor = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            // Top half: Projects + Weekly Progress side by side
            HStack(alignment: .top, spacing: 0) {
                // Left: Projects
                projectsSection
                    .frame(maxWidth: .infinity)

                Divider()

                // Right: Weekly Progress
                weekProgressSection
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)

            Divider()

            // Bottom: 7-Day Plan
            weekPlanSection
                .frame(height: 200)
        }
        .onAppear {
            projectsVM.refresh()
            weekVM.refresh()
            planner.refresh()
        }
    }

    // MARK: - Projects Section

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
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
            .padding(.top, 12)
            .padding(.bottom, 8)

            List {
                ForEach(projectsVM.projects.filter(\.isActive), id: \.id) { project in
                    projectRow(project)
                }

                let inactive = projectsVM.projects.filter { !$0.isActive }
                if !inactive.isEmpty {
                    Section("Inactive") {
                        ForEach(inactive, id: \.id) { project in
                            projectRow(project)
                                .opacity(0.5)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .sheet(isPresented: $showingEditor) {
            ProjectEditorView(viewModel: projectsVM)
        }
    }

    private func projectRow(_ project: Project) -> some View {
        HStack(spacing: 8) {
            ProjectIconView(project: project, size: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(project.name)
                    .font(.body)
                Text("\(TimeFormatting.duration(minutes: project.weeklyGoalMinutes))/week")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Edit") {
                openWindow(id: "tasks", value: project.id)
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }

    // MARK: - Weekly Progress Section

    private var weekProgressSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("This Week")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(weekVM.projects) { project in
                        progressRow(project)
                    }

                    Divider()
                        .padding(.vertical, 4)

                    HStack {
                        Text("Total")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(TimeFormatting.goalProgress(
                            doneMinutes: weekVM.totalDone,
                            goalMinutes: weekVM.totalGoal
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    // Total progress bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.accentColor.opacity(0.2))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.accentColor)
                                .frame(width: geo.size.width * min(1.0, weekVM.totalGoal > 0 ? Double(weekVM.totalDone) / Double(weekVM.totalGoal) : 0))
                        }
                    }
                    .frame(height: 10)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    private func progressRow(_ project: ProjectProgress) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                ProjectIconView(
                    iconType: project.iconType,
                    colorHex: project.colorHex,
                    emoji: project.iconEmoji,
                    logoData: project.logoData,
                    size: 10
                )
                Text(project.name)
                    .font(.subheadline)
                Spacer()
                Text(TimeFormatting.goalProgress(
                    doneMinutes: project.doneMinutes,
                    goalMinutes: project.goalMinutes
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(hex: project.colorHex).opacity(0.2))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(hex: project.colorHex))
                        .frame(width: geo.size.width * min(1.0, project.fraction))
                }
            }
            .frame(height: 8)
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
                    blockCell(block)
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
    }

    private func blockCell(_ block: PlannedBlock) -> some View {
        let height = max(24, CGFloat(block.durationMinutes) / 60.0 * 50.0)
        return VStack(spacing: 1) {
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
    }
}
