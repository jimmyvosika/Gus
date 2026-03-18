import SwiftUI

struct PersonalitiesSettingsPane: View {
    var registry: PersonalityRegistry?
    var calibrationEngine: PersonalityCalibrationEngine?
    @State private var selectedCategory: PersonalityCategory?
    @State private var expandedID: String?
    @State private var showScoreDetail: CalibrationScore?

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

            // Stats + Calibration
            HStack(spacing: 16) {
                Text("\(registry?.allPersonalities.count ?? 0) total")
                    .font(.caption).foregroundStyle(.secondary)
                Text("\(registry?.discoveredPersonalities.count ?? 0) discovered")
                    .font(.caption).foregroundStyle(.orange)

                Spacer()

                if let engine = calibrationEngine {
                    if engine.isRunning {
                        HStack(spacing: 6) {
                            ProgressView(value: engine.progress.fraction)
                                .frame(width: 100)
                            Text("\(engine.progress.completed)/\(engine.progress.total)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Button {
                            Task { await engine.calibrateAll() }
                        } label: {
                            Label("Calibrate Models", systemImage: "wand.and.stars")
                        }
                        .controlSize(.small)

                        if let lastDate = engine.lastCalibratedAt {
                            Text("Last: \(lastDate, style: .relative) ago")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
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
        .sheet(item: $showScoreDetail) { detail in
            CalibrationScoreDetailView(score: detail)
        }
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

                    // Calibration scores
                    if let engine = calibrationEngine {
                        let pScores = engine.scores(for: p.id)
                        if !pScores.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Model Scores").font(.caption2).fontWeight(.medium).foregroundStyle(.secondary)
                                ForEach(pScores, id: \.id) { cal in
                                    HStack(spacing: 6) {
                                        scoreIndicator(cal.score)
                                        Text(cal.modelID)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Text("\(cal.score)/10")
                                            .font(.caption2)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(scoreColor(cal.score))
                                        Spacer()
                                        Button("Details") {
                                            showScoreDetail = cal
                                        }
                                        .buttonStyle(.plain)
                                        .font(.caption2)
                                        .foregroundStyle(.blue)
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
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

    private func scoreIndicator(_ score: Int) -> some View {
        Circle()
            .fill(scoreColor(score))
            .frame(width: 8, height: 8)
    }

    private func scoreColor(_ score: Int) -> Color {
        if score >= 7 { return .green }
        if score >= 4 { return .orange }
        return .red
    }
}

// MARK: - Calibration Score Detail Sheet

struct CalibrationScoreDetailView: View {
    let score: CalibrationScore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(score.personalityID)
                    .font(.headline)
                Text("on")
                    .foregroundStyle(.secondary)
                Text(score.modelID)
                    .font(.headline)
                Spacer()
                Text("\(score.score)/10")
                    .font(.title2.bold())
                    .foregroundStyle(score.score >= 7 ? .green : score.score >= 4 ? .orange : .red)
            }

            Text("Tested: \(score.testedAt, style: .date) at \(score.testedAt, style: .time)")
                .font(.caption).foregroundStyle(.secondary)

            Divider()

            Text("Judge Response").font(.subheadline.bold())
            ScrollView {
                Text(score.judgeResponse)
                    .font(.caption)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 100)

            Text("Test Response").font(.subheadline.bold())
            ScrollView {
                Text(score.testResponse)
                    .font(.caption)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 200)
        }
        .padding()
        .frame(width: 600, height: 500)
    }
}
