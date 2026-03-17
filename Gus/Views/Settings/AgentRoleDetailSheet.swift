import SwiftUI

struct AgentRoleDetailSheet: View {
    let role: AgentRole
    let versionHistory: [AgentRole]
    var onEdit: () -> Void
    var onDuplicate: () -> Void
    var onToggleActive: () -> Void
    var onReset: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack {
                    Image(systemName: (RoleCategory(rawValue: role.category) ?? .execution).icon)
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading) {
                        Text(role.name)
                            .font(.title2.bold())
                        Text(role.slug + " " + role.versionTag)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        Button("Edit Prompt") { onEdit() }
                        Button("Duplicate") { onDuplicate() }
                    }
                }

                Divider()

                // Description
                section("Description") {
                    Text(role.roleDescription)
                }

                // Thinking Style
                section("Thinking Style") {
                    Text(role.thinkingStyle)
                }

                // Priorities
                if !role.priorities.isEmpty {
                    section("Priorities") {
                        ForEach(role.priorities, id: \.self) { p in
                            Label(p, systemImage: "checkmark.circle")
                                .font(.subheadline)
                        }
                    }
                }

                // Negative Constraints
                if !role.negativeConstraints.isEmpty {
                    section("Negative Constraints") {
                        ForEach(role.negativeConstraints, id: \.self) { c in
                            Label(c, systemImage: "xmark.circle")
                                .font(.subheadline)
                                .foregroundStyle(.red)
                        }
                    }
                }

                // Pipeline Phases
                if !role.pipelinePhases.isEmpty {
                    section("Pipeline Phases") {
                        HStack {
                            ForEach(role.pipelinePhases, id: \.self) { phase in
                                Text(phase)
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.blue.opacity(0.1))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }

                // Temperature
                section("Temperature") {
                    Text(String(format: "%.1f", role.temperature))
                        .font(.subheadline.monospaced())
                }

                // Output Format
                if !role.outputFormat.isEmpty {
                    section("Output Format") {
                        Text(role.outputFormat)
                    }
                }

                Divider()

                // Actions
                HStack {
                    Button(role.isActive ? "Deactivate" : "Activate") {
                        onToggleActive()
                    }

                    if let onReset, !role.isBuiltin || role.versionTag != "v1" {
                        Button("Reset to Default") {
                            onReset()
                        }
                    }

                    Spacer()

                    Text("Used \(role.usageCount) times")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Version History
                if versionHistory.count > 1 {
                    section("Version History") {
                        ForEach(versionHistory) { version in
                            HStack {
                                Text(version.versionTag)
                                    .font(.subheadline.monospaced())
                                if version.isActive {
                                    Text("active")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                }
                                if version.isBuiltin {
                                    Text("builtin")
                                        .font(.caption2)
                                        .foregroundStyle(.blue)
                                }
                                Spacer()
                                Text(version.createdAt, style: .date)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .frame(minWidth: 450, minHeight: 400)
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            content()
        }
    }
}
