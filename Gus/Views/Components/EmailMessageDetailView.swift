import SwiftUI
import WebKit

struct EmailMessageDetailView: View {
    let message: EmailMessage
    let onArchive: () -> Void
    let onDelete: () -> Void
    let onStar: () -> Void
    var onConfirmJunk: (() -> Void)? = nil
    var onConfirmNotJunk: (() -> Void)? = nil
    var onBlockSender: (() -> Void)? = nil

    @State private var showThreatDetails = false
    @State private var showAttachmentDrawer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 8) {
                Text(message.subject)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .textSelection(.enabled)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text("From:")
                                .foregroundStyle(.secondary)
                            Text(message.fromName.isEmpty ? message.fromAddress : "\(message.fromName) <\(message.fromAddress)>")
                                .textSelection(.enabled)
                        }
                        .font(.subheadline)

                        if !message.toAddresses.isEmpty {
                            HStack(spacing: 4) {
                                Text("To:")
                                    .foregroundStyle(.secondary)
                                Text(message.toAddresses.joined(separator: ", "))
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }
                            .font(.caption)
                        }

                        if !message.ccAddresses.isEmpty {
                            HStack(spacing: 4) {
                                Text("CC:")
                                    .foregroundStyle(.secondary)
                                Text(message.ccAddresses.joined(separator: ", "))
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }
                            .font(.caption)
                        }
                    }

                    Spacer()

                    Text(message.receivedAt, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Classification + actions row
                HStack(spacing: 12) {
                    if let threat = message.threatCategory, threat != .safe {
                        threatCategoryBadge(threat)
                    }

                    if message.riskScore > 0 {
                        Text("Risk: \(message.riskScore)")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(riskScoreColor.opacity(0.1))
                            .foregroundStyle(riskScoreColor)
                            .clipShape(Capsule())
                    }

                    if let type = message.emailType {
                        Label(type.label, systemImage: type.icon)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.secondary.opacity(0.1))
                            .clipShape(Capsule())
                    }

                    if message.userConfirmedCategory {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .help("User confirmed classification")
                    }

                    if message.hasAttachments {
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

                    HStack(spacing: 8) {
                        Button(action: onStar) {
                            Image(systemName: message.isStarred ? "star.fill" : "star")
                                .foregroundStyle(message.isStarred ? .yellow : .secondary)
                        }
                        .buttonStyle(.plain)

                        Button(action: onArchive) {
                            Image(systemName: "archivebox")
                        }
                        .buttonStyle(.plain)
                        .help("Archive")

                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("Delete")
                    }
                }

                // Quick action buttons for threat-assessed messages
                if message.isThreatAssessed {
                    HStack(spacing: 8) {
                        if let onJunk = onConfirmJunk {
                            Button("Confirm Junk") { onJunk() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.orange)
                        }

                        if let onNotJunk = onConfirmNotJunk {
                            Button("Not Junk") { onNotJunk() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.green)
                        }

                        if let onBlock = onBlockSender {
                            Button("Block Sender") { onBlock() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.red)
                        }

                        Spacer()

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
                if showThreatDetails && message.isThreatAssessed {
                    threatDetailsPanel
                }
            }
            .padding()

            Divider()

            // Attachment Drawer
            if message.hasAttachments && showAttachmentDrawer {
                EmailAttachmentDrawer(messageID: message.id)
                    .transition(.move(edge: .top).combined(with: .opacity))
                Divider()
            }

            // Body
            if !message.bodyHTML.isEmpty {
                EmailHTMLView(html: message.bodyHTML)
            } else {
                ScrollView {
                    Text(message.bodyText)
                        .font(.body)
                        .textSelection(.enabled)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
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

    private var riskScoreColor: Color {
        let score = message.riskScore
        if score >= 70 { return .red }
        if score >= 50 { return .orange }
        if score >= 30 { return .yellow }
        return .green
    }

    // MARK: - Threat Details Panel

    private var threatDetailsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            if let intent = message.aiIntent {
                HStack {
                    Text("AI Intent:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(intent.rawValue)
                        .font(.caption)
                        .fontWeight(.medium)
                }
            }

            if !message.threatReasons.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reasons:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(message.threatReasons, id: \.self) { reason in
                        Text("  \u{2022} \(reason)")
                            .font(.caption)
                    }
                }
            }

            if !message.ruleHits.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(message.ruleHits, id: \.self) { hit in
                            Text(hit)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                } label: {
                    Text("Rule Hits (\(message.ruleHits.count))")
                        .font(.caption)
                }
            }

            HStack(spacing: 12) {
                if message.aiConfidenceMalicious > 0 {
                    Text("Malicious: \(Int(message.aiConfidenceMalicious * 100))%")
                        .font(.caption2)
                        .foregroundStyle(message.aiConfidenceMalicious > 0.5 ? .red : .secondary)
                }
                if message.aiConfidenceBulk > 0 {
                    Text("Bulk: \(Int(message.aiConfidenceBulk * 100))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if message.aiConfidencePersonal > 0 {
                    Text("Personal: \(Int(message.aiConfidencePersonal * 100))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .background(.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct EmailHTMLView: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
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
                color: #333;
                max-width: 100%;
                overflow-x: hidden;
            }
            @media (prefers-color-scheme: dark) {
                body { color: #e0e0e0; background: #1e1e1e; }
                a { color: #6db3f2; }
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
            return .allow
        }
    }
}
