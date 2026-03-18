import SwiftUI

struct OvernightModeSettings: View {
    @Bindable var viewModel: AutopilotViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Enable toggle
            HStack {
                Toggle("Enable Overnight Restrictions", isOn: $viewModel.overnightEnabled)
                    .onChange(of: viewModel.overnightEnabled) { _, _ in
                        viewModel.saveOvernightSettings()
                    }
            }

            if viewModel.overnightEnabled {
                // Time window
                EditorSection("Restriction Window") {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Start Hour").font(.caption).foregroundStyle(.secondary)
                            Picker("", selection: $viewModel.overnightStartHour) {
                                ForEach(0..<24, id: \.self) { h in
                                    Text(formatHour(h)).tag(h)
                                }
                            }
                            .frame(width: 120)
                            .onChange(of: viewModel.overnightStartHour) { _, _ in
                                viewModel.saveOvernightSettings()
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("End Hour").font(.caption).foregroundStyle(.secondary)
                            Picker("", selection: $viewModel.overnightEndHour) {
                                ForEach(0..<24, id: \.self) { h in
                                    Text(formatHour(h)).tag(h)
                                }
                            }
                            .frame(width: 120)
                            .onChange(of: viewModel.overnightEndHour) { _, _ in
                                viewModel.saveOvernightSettings()
                            }
                        }
                    }
                }

                // Restriction summary
                EditorSection("What Overnight Mode Does") {
                    VStack(alignment: .leading, spacing: 6) {
                        restrictionRow("Only low-risk operations auto-approved", icon: "shield.fill", color: .green)
                        restrictionRow("Network writes blocked (curl POST, git push, npm publish)", icon: "network.slash", color: .red)
                        restrictionRow("Credential file access denied", icon: "lock.fill", color: .red)
                        restrictionRow("File writes restricted to project directories only", icon: "folder.fill", color: .orange)
                    }
                }
            }
        }
    }

    private func formatHour(_ hour: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h a"
        let date = Calendar.current.date(from: DateComponents(hour: hour)) ?? Date()
        return formatter.string(from: date)
    }

    private func restrictionRow(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
                .frame(width: 16)
            Text(text)
                .font(.caption)
        }
    }
}
