import SwiftUI

struct WeekView: View {
    @Bindable var viewModel: WeekViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("This Week")
                .font(.headline)

            ForEach(viewModel.projects) { project in
                progressRow(project)
            }

            Divider()

            HStack {
                Text("Total")
                    .font(.headline)
                Spacer()
                Text(TimeFormatting.goalProgress(
                    doneMinutes: viewModel.totalDone,
                    goalMinutes: viewModel.totalGoal
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding()
        .onAppear { viewModel.refresh() }
    }

    private func progressRow(_ project: ProjectProgress) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Circle()
                    .fill(Color(hex: project.colorHex))
                    .frame(width: 10, height: 10)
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
}
