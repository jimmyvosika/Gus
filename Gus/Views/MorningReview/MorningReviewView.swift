import SwiftUI
import SwiftData

struct MorningReviewView: View {
    @State private var viewModel: MorningReviewViewModel
    @State private var needsAttentionExpanded = true
    @State private var completedExpanded = true
    @State private var inProgressExpanded = false
    @State private var unblockedExpanded = false
    @State private var upcomingExpanded = false

    init(modelContext: ModelContext, outcomeTracker: OutcomeTracker? = nil) {
        _viewModel = State(initialValue: MorningReviewViewModel(
            modelContext: modelContext,
            outcomeTracker: outcomeTracker
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                headerView

                // Section 1: Needs Attention
                if !viewModel.needsAttention.isEmpty {
                    CollapsibleSection(
                        title: "Needs Attention",
                        count: viewModel.needsAttention.count,
                        systemImage: "exclamationmark.triangle",
                        tint: .orange,
                        isExpanded: $needsAttentionExpanded
                    ) {
                        ForEach(viewModel.needsAttention) { task in
                            MorningTaskRow(task: task, showLooksGood: false)
                        }
                    }
                }

                // Section 2: Completed Overnight
                if !viewModel.completedOvernight.isEmpty {
                    CollapsibleSection(
                        title: "Completed Overnight",
                        count: viewModel.completedOvernight.count,
                        systemImage: "checkmark.circle",
                        tint: .green,
                        isExpanded: $completedExpanded
                    ) {
                        ForEach(viewModel.completedOvernight) { task in
                            MorningTaskRow(task: task, showLooksGood: true) {
                                viewModel.recordLooksGood(task: task)
                            }
                        }
                    }
                }

                // Section 3: In Progress
                if !viewModel.inProgress.isEmpty {
                    CollapsibleSection(
                        title: "In Progress",
                        count: viewModel.inProgress.count,
                        systemImage: "arrow.clockwise",
                        tint: .blue,
                        isExpanded: $inProgressExpanded
                    ) {
                        ForEach(viewModel.inProgress) { task in
                            MorningTaskRow(task: task, showLooksGood: false)
                        }
                    }
                }

                // Section 4: Unblocked Today
                if !viewModel.unblockedToday.isEmpty {
                    CollapsibleSection(
                        title: "Unblocked Today",
                        count: viewModel.unblockedToday.count,
                        systemImage: "lock.open",
                        tint: .purple,
                        isExpanded: $unblockedExpanded
                    ) {
                        ForEach(viewModel.unblockedToday) { task in
                            MorningTaskRow(task: task, showLooksGood: false)
                        }
                    }
                }

                // Section 5: Cost Summary (always visible)
                costSummaryView

                // Section 6: Upcoming
                if !viewModel.upcomingTasks.isEmpty {
                    CollapsibleSection(
                        title: "Upcoming",
                        count: viewModel.upcomingTasks.count,
                        systemImage: "calendar",
                        tint: .secondary,
                        isExpanded: $upcomingExpanded
                    ) {
                        ForEach(viewModel.upcomingTasks) { task in
                            MorningTaskRow(task: task, showLooksGood: false)
                        }
                    }
                }

                // Mark Reviewed button
                Button("Mark as Reviewed") {
                    viewModel.markReviewed()
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 8)
            }
            .padding()
        }
        .navigationTitle("Morning Review")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .onAppear { viewModel.refresh() }
    }

    private var headerView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Morning Review")
                .font(.title2.bold())
            Text("Since \(viewModel.lastReviewedAt.formatted(.relative(presentation: .named)))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var costSummaryView: some View {
        HStack {
            Image(systemName: "dollarsign.circle")
                .foregroundStyle(.secondary)
            Text(viewModel.costSummary.description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - CollapsibleSection

private struct CollapsibleSection<Content: View>: View {
    let title: String
    let count: Int
    let systemImage: String
    let tint: Color
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.spring(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.headline)
                    Spacer()
                    Text("\(count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                content()
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - MorningTaskRow

private struct MorningTaskRow: View {
    let task: ProjectTask
    let showLooksGood: Bool
    var onLooksGood: (() -> Void)? = nil

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.subheadline)
                    .lineLimit(1)
                if let projectName = task.project?.name {
                    Text(projectName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if showLooksGood, let action = onLooksGood {
                Button("Looks Good") {
                    action()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }
}
