import SwiftUI
import SwiftData

struct EmailDragLearnSheet: View {
    let message: EmailMessage
    let filter: GUSEmailFilter
    @Bindable var viewModel: EmailInboxViewModel

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var customCommand = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("✦")
                        .foregroundStyle(Color(hex: filter.colorHex))
                    Text("GUS is learning")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.6)
                }
                Text("You moved \"\(message.subject)\" to \(filter.name)")
                    .font(.system(size: 14, weight: .semibold))
                Text("I didn't have \(message.fromName.isEmpty ? message.fromAddress : message.fromName) tagged as \(filter.name). What should I do in the future?")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Divider()

            // Preset options
            VStack(spacing: 8) {
                learnOption(
                    icon: "arrow.trianglehead.counterclockwise",
                    title: "Always tag \(senderDomainDisplay) as \(filter.name)",
                    detail: "Create a rule for emails from this sender"
                ) { createAlwaysRule() }

                learnOption(
                    icon: "1.circle",
                    title: "Just this one time",
                    detail: "Apply \(filter.name) to this email only, no rule"
                ) { applyOnce() }

                learnOption(
                    icon: "folder.badge.plus",
                    title: "Tag as \(filter.name) (this email only)",
                    detail: "DEFERRED: folder move requires folder picker — coming soon"
                ) { applyOnce() }
            }

            // GUS command input
            HStack(spacing: 8) {
                Text("✦")
                    .foregroundStyle(Color(hex: filter.colorHex))
                    .font(.system(size: 13))
                TextField("Or tell GUS what to do…", text: $customCommand)
                    .font(.system(size: 12))
                    .textFieldStyle(.plain)
                    .onSubmit { dismiss() }
                if !customCommand.isEmpty {
                    Button("↩") { dismiss() }
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: filter.colorHex))
                        .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(hex: filter.colorHex).opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(hex: filter.colorHex).opacity(0.3), lineWidth: 1.5))
            )

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .buttonStyle(.plain)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    // MARK: - Actions

    private func createAlwaysRule() {
        let spec = Self.ruleSpec(senderAddress: message.fromAddress, filter: filter)
        let rule = EmailFilterRule(name: spec.humanDescription)
        rule.senderDomain = spec.senderDomain ?? ""
        rule.actionRaw = spec.actionType.rawValue
        rule.targetLabel = spec.targetLabel
        rule.isActive = true
        modelContext.insert(rule)
        viewModel.applyGUSFilter(filter, to: message, in: modelContext)
        try? modelContext.save()
        dismiss()
    }

    private func applyOnce() {
        viewModel.applyGUSFilter(filter, to: message, in: modelContext)
        dismiss()
    }

    // MARK: - Static Helpers (testable)

    static func ruleSpec(senderAddress: String, filter: GUSEmailFilter) -> EmailRuleSpec {
        let domain = senderDomain(from: senderAddress)
        return EmailRuleSpec(
            fromPattern: nil,
            senderDomain: domain.isEmpty ? nil : domain,
            subjectPattern: nil,
            actionType: .label,
            targetLabel: filter.name,
            humanDescription: "Emails from \(domain.isEmpty ? senderAddress : domain) → \(filter.name)"
        )
    }

    static func senderDomain(from address: String) -> String {
        let parts = address.components(separatedBy: "@")
        return parts.count >= 2 ? (parts.last ?? "") : address
    }

    private var senderDomainDisplay: String {
        Self.senderDomain(from: message.fromAddress)
    }

    // MARK: - Option Row

    private func learnOption(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, alignment: .top)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}
