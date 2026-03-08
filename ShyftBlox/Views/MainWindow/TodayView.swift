import SwiftUI

struct TodayView: View {
    @Bindable var viewModel: TodayViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Current block
                if !viewModel.runner.state.isIdle {
                    currentBlockCard
                }

                // Queue
                VStack(alignment: .leading, spacing: 8) {
                    Text("Up Next")
                        .font(.headline)

                    if viewModel.queue.isEmpty {
                        Text("No suggestions — all caught up or outside allowed hours.")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(viewModel.queue) { suggestion in
                            queueRow(suggestion)
                        }
                    }
                }

                // 7-Day Plan
                if !viewModel.weekPlan.isEmpty {
                    weekPlanSection
                }
            }
            .padding()
        }
        .onAppear { viewModel.refresh() }
    }

    // MARK: - Current Block

    private var currentBlockCard: some View {
        HStack {
            Circle()
                .fill(Color(hex: "#2D7FF9"))
                .frame(width: 12, height: 12)
            Text("Running")
                .font(.headline)
            Spacer()
            Text(TimeFormatting.countdown(seconds: viewModel.runner.state.remainingSeconds ?? 0))
                .font(.system(.title, design: .monospaced))
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Queue Row

    private func queueRow(_ suggestion: BlockSuggestion) -> some View {
        HStack {
            Circle()
                .fill(Color(hex: suggestion.projectColorHex))
                .frame(width: 10, height: 10)
            Text(suggestion.projectName)
            Text(TimeFormatting.duration(minutes: suggestion.durationMinutes))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Start") {
                viewModel.startBlock(suggestion)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    // MARK: - 7-Day Plan

    private var weekPlanSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("7-Day Plan")
                .font(.headline)

            HStack(alignment: .top, spacing: 6) {
                ForEach(viewModel.weekPlan) { day in
                    dayColumn(day)
                }
            }
        }
    }

    private func dayColumn(_ day: DayPlan) -> some View {
        VStack(spacing: 4) {
            // Day label
            Text(day.dayLabel)
                .font(.caption.weight(day.isToday ? .bold : .regular))
                .foregroundStyle(day.isToday ? .primary : .secondary)

            // Blocks stacked vertically, height proportional to duration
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

            // Total hours for the day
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
