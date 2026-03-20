import SwiftUI

struct AutomationApprovalQueueView: View {
    @Bindable var viewModel: AutomationApprovalQueueViewModel
    @State private var expandedRunIDs: Set<UUID> = []
    @State private var pendingDestructiveApprovalRunID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if viewModel.runs.isEmpty {
                ContentUnavailableView("No automation runs yet", systemImage: "checkmark.seal")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !viewModel.pendingRuns.isEmpty {
                        Section("Pending approval") {
                            ForEach(viewModel.pendingRuns, id: \.id) { run in
                                runCard(run)
                            }
                        }
                    }
                    if !viewModel.recentRuns.isEmpty {
                        Section("Recent automation") {
                            ForEach(viewModel.recentRuns, id: \.id) { run in
                                runCard(run)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .padding()
        .frame(minWidth: 620, minHeight: 460)
        .onAppear { viewModel.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .automationRunsDidChange)) { _ in
            viewModel.refresh()
        }
        .alert("Confirm destructive automation", isPresented: Binding(
            get: { pendingDestructiveApprovalRunID != nil },
            set: { if !$0 { pendingDestructiveApprovalRunID = nil } }
        )) {
            Button("Approve and Execute", role: .destructive) {
                if let run = runForPendingDestructiveApproval() {
                    Task { await viewModel.approve(run) }
                }
                pendingDestructiveApprovalRunID = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDestructiveApprovalRunID = nil
            }
        } message: {
            Text("This run includes destructive steps. Review the preview before confirming.")
        }
    }

    private var header: some View {
        HStack {
            Text("Automation Queue")
                .font(.headline)
            Spacer()
            if viewModel.pendingApprovalCount > 0 {
                Label("\(viewModel.pendingApprovalCount)", systemImage: "clock.badge.exclamationmark")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.orange.opacity(0.18))
                    .clipShape(Capsule())
            }
        }
    }

    @ViewBuilder
    private func runCard(_ run: AutomationRun) -> some View {
        let steps = viewModel.steps(for: run)
        let isExpanded = expandedRunIDs.contains(run.id)
        let hasDestructive = steps.contains(where: \.isDestructive)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(run.ruleName.isEmpty ? "Automation Rule" : run.ruleName)
                        .font(.subheadline.weight(.semibold))
                    Text(run.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !run.triggerReason.isEmpty || !run.triggerProviderMessageID.isEmpty {
                        Text("Triggered: \(run.triggerReason.isEmpty ? run.triggerProviderMessageID : run.triggerReason)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text("Account \(String(run.accountID.uuidString.prefix(6))) • \(run.status.rawValue)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(isExpanded ? "Hide steps" : "Inspect steps") {
                    toggleExpanded(run.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if hasDestructive {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Destructive action preview", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    ForEach(steps.filter(\.isDestructive), id: \.id) { step in
                        Text("• \(humanActionLabel(step)) for message \(step.providerMessageID)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(8)
                .background(.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(steps, id: \.id) { step in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(humanActionLabel(step))
                                    .font(.caption.weight(.semibold))
                                Text("Message \(step.providerMessageID) • \(step.status.rawValue)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if !step.errorDetail.isEmpty {
                                    Text(step.errorDetail)
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                }
                            }
                            Spacer()
                            if step.status == .awaitingApproval || step.status == .pending {
                                Button("Approve") {
                                    Task { await viewModel.approveStep(step, in: run) }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                Button("Reject") {
                                    viewModel.rejectStep(step)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(8)
                .background(.quaternary.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                if run.status == .awaitingApproval || run.status == .pending || run.status == .approved {
                    Button("Approve run") {
                        if hasDestructive {
                            pendingDestructiveApprovalRunID = run.id
                        } else {
                            Task { await viewModel.approve(run) }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("Reject run") {
                        viewModel.reject(run)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                if run.status == .completed && steps.contains(where: \.canUndo) {
                    Button("Rollback") {
                        Task { await viewModel.rollback(run) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func runForPendingDestructiveApproval() -> AutomationRun? {
        guard let pendingDestructiveApprovalRunID else { return nil }
        return viewModel.pendingRuns.first(where: { $0.id == pendingDestructiveApprovalRunID })
    }

    private func toggleExpanded(_ runID: UUID) {
        if expandedRunIDs.contains(runID) {
            expandedRunIDs.remove(runID)
        } else {
            expandedRunIDs.insert(runID)
        }
    }

    private func humanActionLabel(_ step: AutomationRunStep) -> String {
        switch step.actionType {
        case "moveToFolder":
            return "Move to \(step.destinationFolder)"
        case "permanentDelete":
            return "Permanent delete"
        case "markRead":
            return "Mark read"
        case "delete":
            return "Delete"
        case "archive":
            return "Archive"
        default:
            return step.actionType
        }
    }
}
