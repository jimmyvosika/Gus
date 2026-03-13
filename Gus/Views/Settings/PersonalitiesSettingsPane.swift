import SwiftUI

struct PersonalitiesSettingsPane: View {
    var registry: PersonalityRegistry?
    @State private var selectedCategory: PersonalityCategory?
    @State private var expandedID: String?

    private var personalities: [AgentPersonality] {
        if let cat = selectedCategory {
            return registry?.personalities(in: cat) ?? []
        }
        return registry?.allPersonalities ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Agent Personalities")
                .font(.title2)
                .fontWeight(.semibold)

            // Category filter
            HStack {
                categoryFilterButton(label: "All", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }
                ForEach(PersonalityCategory.allCases, id: \.self) { cat in
                    categoryFilterButton(label: cat.label, isSelected: selectedCategory == cat) {
                        selectedCategory = cat
                    }
                }
            }

            // Stats
            HStack(spacing: 16) {
                Text("\(registry?.allPersonalities.count ?? 0) total")
                    .font(.caption).foregroundStyle(.secondary)
                Text("\(registry?.discoveredPersonalities.count ?? 0) discovered")
                    .font(.caption).foregroundStyle(.orange)
            }

            Divider()

            // List
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(personalities, id: \.id) { p in
                        personalityRow(p)
                    }
                }
            }
        }
        .padding()
    }

    @ViewBuilder
    private func categoryFilterButton(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        if isSelected {
            Button(label, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        } else {
            Button(label, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private func personalityRow(_ p: AgentPersonality) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: p.category.icon)
                    .foregroundStyle(.secondary)
                Text(p.name)
                    .fontWeight(.medium)
                if !p.isBuiltIn {
                    Text("Discovered")
                        .font(.caption2)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.orange.opacity(0.2), in: Capsule())
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { p.isEnabled },
                    set: { newValue in
                        registry?.setEnabled(id: p.id, enabled: newValue)
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                Text("\(Int(p.confidence * 100))%")
                    .font(.caption)
                    .foregroundStyle(p.confidence > 0.7 ? .green : p.confidence > 0.4 ? .orange : .red)
                Text("\(p.usageCount) uses")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    withAnimation { expandedID = expandedID == p.id ? nil : p.id }
                } label: {
                    Image(systemName: expandedID == p.id ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.plain)
            }

            if expandedID == p.id {
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.mission).font(.caption).foregroundStyle(.secondary)
                    Text("Thinking: \(p.thinkingStyle)").font(.caption2).foregroundStyle(.tertiary)
                    Text("Priorities: \(p.priorities.joined(separator: ", "))").font(.caption2).foregroundStyle(.tertiary)
                    if !p.avoidances.isEmpty {
                        Text("Avoids: \(p.avoidances.joined(separator: ", "))").font(.caption2).foregroundStyle(.tertiary)
                    }
                    if let model = p.bestModelID {
                        Text("Best model: \(model)").font(.caption2).foregroundStyle(.tertiary)
                    }
                    if !p.isBuiltIn {
                        HStack {
                            Button("Delete") { registry?.retire(id: p.id) }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .padding(.leading, 24)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(expandedID == p.id ? Color.primary.opacity(0.03) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}
