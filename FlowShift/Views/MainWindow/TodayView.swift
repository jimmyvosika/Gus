import SwiftUI

struct TodayView: View {
    @Bindable var viewModel: TodayViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Current block
            if !viewModel.runner.state.isIdle {
                currentBlockCard
            }

            // Queue
            Text("Up Next")
                .font(.headline)

            if viewModel.queue.isEmpty {
                Text("No suggestions — all caught up or outside allowed hours.")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ForEach(viewModel.queue) { suggestion in
                    queueRow(suggestion)
                }
            }

            Spacer()
        }
        .padding()
        .onAppear { viewModel.refresh() }
    }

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
}
