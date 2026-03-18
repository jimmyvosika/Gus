import SwiftUI
import SwiftData

struct MorningReviewView: View {
    @State private var viewModel: MorningReviewViewModel
    private let costTrendingService: CostTrendingService?
    @State private var needsAttentionExpanded = true
    @State private var completedExpanded = true
    @State private var inProgressExpanded = false
    @State private var unblockedExpanded = false
    @State private var upcomingExpanded = false

    init(modelContext: ModelContext, outcomeTracker: OutcomeTracker? = nil, costTrendingService: CostTrendingService? = nil) {
        _viewModel = State(initialValue: MorningReviewViewModel(
            modelContext: modelContext,
            outcomeTracker: outcomeTracker
        ))
        self.costTrendingService = costTrendingService
    }

    private var allSectionsEmpty: Bool {
        viewModel.needsAttention.isEmpty &&
        viewModel.completedOvernight.isEmpty &&
        viewModel.inProgress.isEmpty &&
        viewModel.unblockedToday.isEmpty &&
        viewModel.upcomingTasks.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                headerView

                if allSectionsEmpty {
                    emptyStateView
                } else {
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
                                MorningTaskRow(task: task, showLooksGood: !task.lastPipelineModelID.isEmpty) {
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

                    // Section 5: Cost Summary
                    CostSummaryWidget(costTrendingService: costTrendingService)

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
                }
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
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Morning Review")
                    .font(.title2.bold())
                Text("Since \(viewModel.lastReviewedAt.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Mark Reviewed") {
                viewModel.markReviewed()
                viewModel.refresh()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 48))
                .foregroundStyle(.green)
            Text("All clear!")
                .font(.title3.bold())
            Text("No tasks need your attention right now.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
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
    @State private var didTapLooksGood = false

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
                Button {
                    guard !didTapLooksGood else { return }
                    didTapLooksGood = true
                    action()
                } label: {
                    Label(didTapLooksGood ? "Noted" : "Looks Good",
                          systemImage: didTapLooksGood ? "checkmark" : "hand.thumbsup")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(didTapLooksGood)
            }
        }
        .padding(.vertical, 4)
    }
}
