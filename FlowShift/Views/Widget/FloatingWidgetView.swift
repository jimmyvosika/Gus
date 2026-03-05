import SwiftUI

struct FloatingWidgetView: View {
    let runner: RunnerService

    @State private var isPulsing = false

    var body: some View {
        VStack(spacing: 0) {
            // Project color bar
            Rectangle()
                .fill(projectColor)
                .frame(height: 4)

            VStack(spacing: 4) {
                Text(projectName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(countdownText)
                    .font(.system(size: 32, weight: .medium, design: .monospaced))
                    .foregroundStyle(runner.blockCompleted ? .red : .primary)
                    .scaleEffect(isPulsing ? 1.05 : 1.0)
                    .animation(
                        runner.fiveMinuteWarningFired && !runner.blockCompleted
                            ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                            : .default,
                        value: isPulsing
                    )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 180, height: 72)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onChange(of: runner.fiveMinuteWarningFired) { _, newValue in
            isPulsing = newValue
        }
    }

    private var projectName: String {
        if runner.state.isIdle { return "FlowShift" }
        return "Working"
    }

    private var countdownText: String {
        guard let remaining = runner.state.remainingSeconds else { return "--:--" }
        return TimeFormatting.countdown(seconds: remaining)
    }

    private var projectColor: Color {
        runner.state.isIdle ? .gray : .accentColor
    }
}
