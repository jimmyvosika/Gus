import SwiftUI
import WebKit
import SwiftData

struct EmailMessageDetailView: View {
    let message: EmailMessage
    let onArchive: (EmailMessage) -> Void
    let onDelete: (EmailMessage) -> Void
    let onStar: (EmailMessage) -> Void
    var onConfirmJunk: ((EmailMessage) -> Void)? = nil
    var onConfirmNotJunk: ((EmailMessage) -> Void)? = nil
    var onBlockSender: ((EmailMessage) -> Void)? = nil
    var onMarkRead: ((EmailMessage) -> Void)? = nil
    var onMarkUnread: ((EmailMessage) -> Void)? = nil
    var onReply: ((EmailMessage) -> Void)? = nil
    var onReplyAll: ((EmailMessage) -> Void)? = nil
    var onForward: ((EmailMessage) -> Void)? = nil

    @State private var showThreatDetails = false
    @State private var showAttachmentDrawer = false
    @State private var threadMessages: [EmailMessage] = []
    @State private var selectedThreadMessageID: UUID? = nil
    @Environment(\.modelContext) private var modelContext

    private var displayedMessage: EmailMessage {
        Self.resolveDisplayedMessage(
            primaryMessage: message,
            threadMessages: threadMessages,
            selectedThreadMessageID: selectedThreadMessageID
        )
    }

    /// Pure resolution logic extracted for testability.
    /// Returns the thread-selected message only when it belongs to the same thread
    /// as the primary (list-selected) message; otherwise falls back to primary.
    static func resolveDisplayedMessage(
        primaryMessage: EmailMessage,
        threadMessages: [EmailMessage],
        selectedThreadMessageID: UUID?
    ) -> EmailMessage {
        if let selectedThreadMessageID,
           let selected = threadMessages.first(where: { $0.id == selectedThreadMessageID }),
           selected.threadID == primaryMessage.threadID {
            return selected
        }
        return primaryMessage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header — dark background for visual separation from the white email body
            VStack(alignment: .leading, spacing: 8) {
                Text(displayedMessage.subject)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .textSelection(.enabled)

                if threadMessages.count > 1 {
                    let isSubMessage = displayedMessage.id != message.id
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                            .font(.caption2)
                        if isSubMessage {
                            Text("Thread (\(threadMessages.count)) — viewing reply from \(displayedMessage.fromName.isEmpty ? displayedMessage.fromAddress : displayedMessage.fromName)")
                        } else {
                            Text("Thread (\(threadMessages.count))")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Text("From:")
                                    .foregroundStyle(.secondary)
                                Text(displayedMessage.fromName.isEmpty ? displayedMessage.fromAddress : "\(displayedMessage.fromName) <\(displayedMessage.fromAddress)>")
                                    .textSelection(.enabled)
                            }

                            Text(displayedMessage.isRead ? "Read" : "Unread")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(displayedMessage.isRead ? Color.secondary.opacity(0.12) : Color.blue.opacity(0.15))
                                .foregroundColor(displayedMessage.isRead ? Color.secondary : Color.blue)
                                .clipShape(Capsule())
                        }
                        .font(.subheadline)

                        if !displayedMessage.toAddresses.isEmpty {
                            HStack(spacing: 4) {
                                Text("To:")
                                    .foregroundStyle(.secondary)
                                Text(displayedMessage.toAddresses.joined(separator: ", "))
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }
                            .font(.caption)
                        }

                        if !displayedMessage.ccAddresses.isEmpty {
                            HStack(spacing: 4) {
                                Text("CC:")
                                    .foregroundStyle(.secondary)
                                Text(displayedMessage.ccAddresses.joined(separator: ", "))
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }
                            .font(.caption)
                        }
                    }

                    Spacer()

                    Text(fullDateString(displayedMessage.receivedAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Classification + actions row
                HStack(spacing: 12) {
                    if let threat = displayedMessage.threatCategory, threat != .safe {
                        threatCategoryBadge(threat)
                    }

                    if displayedMessage.riskScore > 0 {
                        Text("Risk: \(displayedMessage.riskScore)")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(riskScoreColor(for: displayedMessage).opacity(0.1))
                            .foregroundStyle(riskScoreColor(for: displayedMessage))
                            .clipShape(Capsule())
                    }

                    if let type = displayedMessage.emailType {
                        Label(type.label, systemImage: type.icon)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.secondary.opacity(0.1))
                            .clipShape(Capsule())
                    }

                    if displayedMessage.userConfirmedCategory {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .help("User confirmed classification")
                    }

                    if displayedMessage.hasAttachments {
                        Button {
                            withAnimation { showAttachmentDrawer.toggle() }
                        } label: {
                            Label("Attachments", systemImage: "paperclip")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.blue.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    HStack(spacing: 12) {
                        // Reply / Reply All / Forward
                        HStack(spacing: 4) {
                            if let onReply {
                                Button { onReply(displayedMessage) } label: {
                                    Image(systemName: "arrowshape.turn.up.left")
                                }
                                .buttonStyle(.plain)
                                .help("Reply")
                            }
                            if let onReplyAll {
                                Button { onReplyAll(displayedMessage) } label: {
                                    Image(systemName: "arrowshape.turn.up.left.2")
                                }
                                .buttonStyle(.plain)
                                .help("Reply All")
                            }
                            if let onForward {
                                Button { onForward(displayedMessage) } label: {
                                    Image(systemName: "arrowshape.turn.up.right")
                                }
                                .buttonStyle(.plain)
                                .help("Forward")
                            }
                        }

                        Divider().frame(height: 16)

                        // Star / Read state / Archive / Delete
                        HStack(spacing: 4) {
                            Button { onStar(displayedMessage) } label: {
                                Image(systemName: displayedMessage.isStarred ? "star.fill" : "star")
                                    .foregroundStyle(displayedMessage.isStarred ? .yellow : .secondary)
                            }
                            .buttonStyle(.plain)

                            if displayedMessage.isRead {
                                if let onMarkUnread {
                                    Button { onMarkUnread(displayedMessage) } label: {
                                        Image(systemName: "envelope.badge")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Mark as Unread")
                                }
                            } else {
                                if let onMarkRead {
                                    Button { onMarkRead(displayedMessage) } label: {
                                        Image(systemName: "envelope.open")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Mark as Read")
                                }
                            }

                            Button { onArchive(displayedMessage) } label: {
                                Image(systemName: "archivebox")
                            }
                            .buttonStyle(.plain)
                            .help("Archive")

                            Button { onDelete(displayedMessage) } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .help("Delete")
                        }
                    }
                }

                // Quick action buttons — always visible
                HStack(spacing: 8) {
                    if let onJunk = onConfirmJunk {
                        Button("Junk") { onJunk(displayedMessage) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.orange)
                    }

                    if let onNotJunk = onConfirmNotJunk {
                        Button("Not Junk") { onNotJunk(displayedMessage) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.green)
                    }

                    if let onBlock = onBlockSender {
                        Button("Block") { onBlock(displayedMessage) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.red)
                    }

                    Spacer()

                    if displayedMessage.isThreatAssessed {
                        Button {
                            withAnimation { showThreatDetails.toggle() }
                        } label: {
                            Label("Details", systemImage: showThreatDetails ? "chevron.up" : "chevron.down")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Collapsible threat details
                if showThreatDetails && displayedMessage.isThreatAssessed {
                    threatDetailsPanel(for: displayedMessage)
                }
            }
            .padding()
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            if threadMessages.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(threadMessages, id: \.id) { threadMessage in
                            let isActive = selectedThreadMessageID == threadMessage.id
                            Button {
                                selectedThreadMessageID = threadMessage.id
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(threadMessage.fromName.isEmpty ? threadMessage.fromAddress : threadMessage.fromName)
                                        .font(.caption)
                                        .fontWeight(isActive ? .bold : .medium)
                                        .lineLimit(1)
                                    Text(threadMessage.receivedAt, style: .relative)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(isActive ? .blue.opacity(0.16) : .secondary.opacity(0.08))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(isActive ? .blue.opacity(0.4) : .clear, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(threadMessage.fromName.isEmpty ? threadMessage.fromAddress : threadMessage.fromName), \(isActive ? "currently displayed" : "tap to view")")
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                Divider()
            }

            // Attachment Drawer
            if displayedMessage.hasAttachments && showAttachmentDrawer {
                EmailAttachmentDrawer(messageID: displayedMessage.id)
                    .transition(.move(edge: .top).combined(with: .opacity))
                Divider()
            }

            // Body — keyed by displayed message to force re-render on thread switch
            if !displayedMessage.bodyHTML.isEmpty {
                EmailHTMLView(html: displayedMessage.bodyHTML)
                    .id(displayedMessage.id)
                    .background(Color(nsColor: .textBackgroundColor))
            } else {
                ScrollView {
                    Text(displayedMessage.bodyText)
                        .font(.body)
                        .textSelection(.enabled)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(displayedMessage.id)
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Email from \(displayedMessage.fromName.isEmpty ? displayedMessage.fromAddress : displayedMessage.fromName): \(displayedMessage.subject)")
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { loadThreadMessages() }
        .onChange(of: message.id) { _, _ in
            selectedThreadMessageID = message.id
            loadThreadMessages()
        }
    }

    // MARK: - Helpers

    private func fullDateString(_ date: Date) -> String {
        let cal = Calendar.current
        let day = cal.component(.day, from: date)
        let suffix: String
        switch day {
        case 11, 12, 13: suffix = "th"
        default:
            switch day % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMMM d"
        let datePart = f.string(from: date)
        f.dateFormat = "yyyy"
        let yearPart = f.string(from: date)
        f.dateFormat = "h:mm a"
        let timePart = f.string(from: date)
        return "\(datePart)\(suffix), \(yearPart), \(timePart)"
    }

    // MARK: - Threat Badge

    private func threatCategoryBadge(_ threat: ThreatCategory) -> some View {
        let (text, color): (String, Color) = switch threat {
        case .safe: ("Safe", .green)
        case .bulk: ("Bulk", .gray)
        case .spam: ("Spam", .orange)
        case .suspicious: ("Suspicious", .yellow)
        case .phishing: ("Phishing", .red)
        case .highRisk: ("HIGH RISK", .red)
        }
        return HStack(spacing: 4) {
            if threat == .phishing || threat == .highRisk {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.caption2)
            }
            Text(text)
                .font(.caption)
                .fontWeight(threat == .highRisk ? .bold : .medium)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.15))
        .foregroundStyle(color)
        .clipShape(Capsule())
    }

    private func riskScoreColor(for msg: EmailMessage) -> Color {
        let score = msg.riskScore
        if score >= 70 { return .red }
        if score >= 50 { return .orange }
        if score >= 30 { return .yellow }
        return .green
    }

    // MARK: - Threat Details Panel

    @ViewBuilder
    private func threatDetailsPanel(for msg: EmailMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            if let intent = msg.aiIntent {
                HStack {
                    Text("AI Intent:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(intent.rawValue)
                        .font(.caption)
                        .fontWeight(.medium)
                }
            }

            if !msg.threatReasons.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reasons:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(msg.threatReasons, id: \.self) { reason in
                        Text("  \u{2022} \(reason)")
                            .font(.caption)
                    }
                }
            }

            if !msg.ruleHits.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(msg.ruleHits, id: \.self) { hit in
                            Text(hit)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                } label: {
                    Text("Rule Hits (\(msg.ruleHits.count))")
                        .font(.caption)
                }
            }

            HStack(spacing: 12) {
                if msg.aiConfidenceMalicious > 0 {
                    Text("Malicious: \(Int(msg.aiConfidenceMalicious * 100))%")
                        .font(.caption2)
                        .foregroundStyle(msg.aiConfidenceMalicious > 0.5 ? .red : .secondary)
                }
                if msg.aiConfidenceBulk > 0 {
                    Text("Bulk: \(Int(msg.aiConfidenceBulk * 100))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if msg.aiConfidencePersonal > 0 {
                    Text("Personal: \(Int(msg.aiConfidencePersonal * 100))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .background(.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    /// On inbox row change the thread sub-selection must reset to the newly
    /// selected message so headers never lie. Pure function for testability.
    static func resolveThreadSelectionOnMessageChange(
        newMessageID: UUID,
        loadedThreadMessages: [EmailMessage],
        previousSelectedID: UUID?
    ) -> UUID {
        newMessageID
    }

    private func loadThreadMessages() {
        guard !message.threadID.isEmpty else {
            threadMessages = [message]
            selectedThreadMessageID = message.id
            return
        }
        let accountID = message.accountID
        let threadID = message.threadID
        let descriptor = FetchDescriptor<EmailMessage>(
            predicate: #Predicate {
                $0.accountID == accountID && $0.threadID == threadID
            },
            sortBy: [SortDescriptor(\.receivedAt)]
        )
        let loaded = (try? modelContext.fetch(descriptor)) ?? [message]
        threadMessages = loaded
        selectedThreadMessageID = message.id
    }
}

struct EmailHTMLView: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let styledHTML = """
        <html>
        <head>
        <style>
            body {
                font-family: -apple-system, BlinkMacSystemFont, sans-serif;
                font-size: 14px;
                line-height: 1.5;
                padding: 16px;
                color: #1f1f1f;
                background-color: transparent;
                max-width: 100%;
                overflow-x: hidden;
            }
            img { max-width: 100%; height: auto; }
        </style>
        </head>
        <body>\(html)</body>
        </html>
        """
        webView.loadHTMLString(styledHTML, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                return .cancel
            }
            if navigationAction.request.url?.scheme?.hasPrefix("http") == true,
               navigationAction.navigationType != .other {
                return .cancel
            }
            return .allow
        }
    }
}
