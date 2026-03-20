import SwiftUI

struct EmailMessageRow: View {
    let message: EmailMessage
    var accountBadgeText: String? = nil
    let onStar: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            threatIndicator
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(message.fromName.isEmpty ? message.fromAddress : message.fromName)
                        .font(.headline)
                        .fontWeight(message.isRead ? .regular : .bold)
                        .lineLimit(1)

                    if let accountBadgeText {
                        Text(accountBadgeText)
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text(formattedTime(message.receivedAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(message.subject)
                    .font(.subheadline)
                    .fontWeight(message.isRead ? .regular : .semibold)
                    .lineLimit(1)

                Text(message.snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            VStack(spacing: 4) {
                Button(action: onStar) {
                    Image(systemName: message.isStarred ? "star.fill" : "star")
                        .foregroundStyle(message.isStarred ? .yellow : .secondary)
                }
                .buttonStyle(.plain)

                if message.hasAttachments {
                    attachmentIndicator
                }

                threatBadge
            }
        }
        .padding(.vertical, 4)
        .draggable(EmailMessageTransferable(providerMessageID: message.providerMessageID))
    }

    // MARK: - Attachment Indicator

    @ViewBuilder
    private var attachmentIndicator: some View {
        // Show file-type-aware icons for attachments
        Image(systemName: "paperclip")
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
    }

    // MARK: - Threat Indicator

    @ViewBuilder
    private var threatIndicator: some View {
        if !message.isRead {
            Circle()
                .fill(threatDotColor)
                .frame(width: 8, height: 8)
        } else {
            Circle()
                .fill(.clear)
                .frame(width: 8, height: 8)
        }
    }

    private var threatDotColor: Color {
        guard let category = message.threatCategory else { return .blue }
        switch category {
        case .safe: return .blue
        case .bulk: return .blue
        case .spam: return .orange
        case .suspicious: return .yellow
        case .phishing: return .red
        case .highRisk: return .red
        }
    }

    // MARK: - Threat Badge

    @ViewBuilder
    private var threatBadge: some View {
        if let category = message.threatCategory {
            switch category {
            case .safe:
                EmptyView()
            case .bulk:
                badgePill("Bulk", color: .gray)
            case .spam:
                badgePill("Spam", color: .orange)
            case .suspicious:
                badgePill("Suspicious", color: .yellow)
            case .phishing:
                badgePill("Phishing", color: .red)
            case .highRisk:
                HStack(spacing: 2) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 8))
                    Text("DANGER")
                        .font(.system(size: 8, weight: .bold))
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.red.opacity(0.2))
                .foregroundStyle(.red)
                .clipShape(Capsule())
            }
        } else if let type = message.emailType {
            badgePill(type.label, color: colorForEmailType(type))
        }
    }

    private func badgePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private func formattedTime(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            let f = DateFormatter(); f.dateFormat = "h:mm a"; return f.string(from: date)
        }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if let weekAgo = cal.date(byAdding: .day, value: -6, to: .now), date >= weekAgo {
            let f = DateFormatter(); f.dateFormat = "EEE"; return f.string(from: date)
        }
        if cal.component(.year, from: date) == cal.component(.year, from: .now) {
            let f = DateFormatter(); f.dateFormat = "MMM d"; return f.string(from: date)
        }
        let f = DateFormatter(); f.dateFormat = "M/d/yy"; return f.string(from: date)
    }

    private func colorForEmailType(_ type: EmailType) -> Color {
        switch type {
        case .personal: .blue
        case .business: .purple
        case .newsletter: .green
        case .marketing: .orange
        case .notification: .cyan
        case .order: .brown
        case .social: .pink
        case .spam: .red
        }
    }
}
