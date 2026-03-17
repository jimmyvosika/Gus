import SwiftUI

struct BudgetsSettingsPane: View {
    var budgetEnforcementService: BudgetEnforcementService?
    var personalityRegistry: PersonalityRegistry?

    @State private var bulkAmount: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Summary
                if let service = budgetEnforcementService {
                    let allBudgets = service.budgets()
                    let totalSpent = allBudgets.reduce(0) { $0 + $1.currentMonthSpendCents }
                    let totalAllocated = allBudgets.filter { $0.monthlyLimitCents > 0 }.reduce(0) { $0 + $1.monthlyLimitCents }

                    HStack(spacing: 20) {
                        VStack {
                            Text("Spent This Month")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(formatCents(totalSpent))
                                .font(.title2.weight(.semibold))
                        }
                        VStack {
                            Text("Total Allocated")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(totalAllocated > 0 ? formatCents(totalAllocated) : "—")
                                .font(.title2.weight(.semibold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(.quaternary.opacity(0.5))
                    .cornerRadius(8)
                }

                // Bulk action
                GroupBox("Bulk Actions") {
                    HStack {
                        Text("Set all budgets to:")
                        TextField("$ amount", text: $bulkAmount)
                            .frame(width: 80)
                        Button("Apply") {
                            if let dollars = Double(bulkAmount) {
                                budgetEnforcementService?.setAllBudgets(monthlyLimitCents: Int(dollars * 100))
                                bulkAmount = ""
                            }
                        }
                        .disabled(Double(bulkAmount) == nil)
                    }
                    .padding(4)
                }

                // Per-personality table
                GroupBox("Per-Personality Budgets") {
                    VStack(spacing: 0) {
                        // Header
                        HStack {
                            Text("Personality").font(.caption.weight(.semibold)).frame(width: 140, alignment: .leading)
                            Text("Category").font(.caption.weight(.semibold)).frame(width: 80, alignment: .leading)
                            Text("Limit/mo").font(.caption.weight(.semibold)).frame(width: 70, alignment: .trailing)
                            Text("Spent").font(.caption.weight(.semibold)).frame(width: 60, alignment: .trailing)
                            Text("Usage").font(.caption.weight(.semibold)).frame(width: 80)
                            Text("Status").font(.caption.weight(.semibold)).frame(width: 70)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)

                        Divider()

                        if let registry = personalityRegistry {
                            ForEach(registry.enabledPersonalities) { personality in
                                BudgetRow(
                                    personality: personality,
                                    budget: budgetEnforcementService?.budgets().first { $0.personalityID == personality.id },
                                    onSetLimit: { cents in
                                        budgetEnforcementService?.setBudget(personalityID: personality.id, monthlyLimitCents: cents)
                                    },
                                    onResume: {
                                        budgetEnforcementService?.resume(personalityID: personality.id)
                                    }
                                )
                            }
                        }
                    }
                    .padding(4)
                }
            }
            .padding()
        }
    }

    private func formatCents(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100.0)
    }
}

private struct BudgetRow: View {
    let personality: AgentPersonality
    let budget: PersonalityBudget?
    let onSetLimit: (Int) -> Void
    let onResume: () -> Void

    @State private var limitText: String = ""
    @State private var isEditing = false

    var body: some View {
        let spent = budget?.currentMonthSpendCents ?? 0
        let limit = budget?.monthlyLimitCents ?? 0
        let percent = limit > 0 ? min(spent * 100 / limit, 100) : 0
        let isPaused = budget?.isPaused ?? false

        HStack {
            Text(personality.name)
                .font(.caption)
                .frame(width: 140, alignment: .leading)
                .lineLimit(1)

            Text(personality.category.rawValue)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)

            // Editable limit
            if isEditing {
                TextField("$", text: $limitText, onCommit: {
                    if let dollars = Double(limitText) {
                        onSetLimit(Int(dollars * 100))
                    }
                    isEditing = false
                })
                .font(.caption)
                .frame(width: 70)
                .textFieldStyle(.roundedBorder)
            } else {
                Text(limit > 0 ? formatCents(limit) : "—")
                    .font(.caption)
                    .frame(width: 70, alignment: .trailing)
                    .onTapGesture {
                        limitText = limit > 0 ? String(format: "%.2f", Double(limit) / 100.0) : ""
                        isEditing = true
                    }
            }

            // Spent
            Text(formatCents(spent))
                .font(.caption)
                .frame(width: 60, alignment: .trailing)

            // Utilization bar
            if limit > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.quaternary)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(barColor(percent: percent))
                            .frame(width: geo.size.width * CGFloat(min(percent, 100)) / 100.0)
                    }
                }
                .frame(width: 80, height: 12)
            } else {
                Text("—")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(width: 80)
            }

            // Status
            if isPaused {
                HStack(spacing: 2) {
                    Text("Paused")
                        .font(.caption2)
                        .foregroundStyle(.red)
                    Button("Resume") { onResume() }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                }
                .frame(width: 70)
            } else if limit > 0 && percent >= 80 {
                Text("Warning")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .frame(width: 70)
            } else {
                Text("Active")
                    .font(.caption2)
                    .foregroundStyle(.green)
                    .frame(width: 70)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }

    private func barColor(percent: Int) -> Color {
        if percent >= 100 { return .red }
        if percent >= 80 { return .orange }
        return .green
    }

    private func formatCents(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100.0)
    }
}
