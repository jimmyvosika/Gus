import SwiftUI
import WebKit

struct EmailMessageDetailView: View {
    let message: EmailMessage
    let onArchive: () -> Void
    let onDelete: () -> Void
    let onStar: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 8) {
                Text(message.subject)
                    .font(.title2)
                    .fontWeight(.semibold)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text("From:")
                                .foregroundStyle(.secondary)
                            Text(message.fromName.isEmpty ? message.fromAddress : "\(message.fromName) <\(message.fromAddress)>")
                        }
                        .font(.subheadline)

                        if !message.toAddresses.isEmpty {
                            HStack(spacing: 4) {
                                Text("To:")
                                    .foregroundStyle(.secondary)
                                Text(message.toAddresses.joined(separator: ", "))
                                    .lineLimit(1)
                            }
                            .font(.caption)
                        }

                        if !message.ccAddresses.isEmpty {
                            HStack(spacing: 4) {
                                Text("CC:")
                                    .foregroundStyle(.secondary)
                                Text(message.ccAddresses.joined(separator: ", "))
                                    .lineLimit(1)
                            }
                            .font(.caption)
                        }
                    }

                    Spacer()

                    Text(message.receivedAt, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    if let type = message.emailType {
                        Label(type.label, systemImage: type.icon)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.secondary.opacity(0.1))
                            .clipShape(Capsule())
                    }

                    if let tone = message.tone {
                        Text(tone.label)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.secondary.opacity(0.1))
                            .clipShape(Capsule())
                    }

                    if let urgency = message.urgency, urgency != .none {
                        Text(urgency.label)
                            .font(.caption)
                            .foregroundStyle(urgency == .high ? .red : .orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((urgency == .high ? Color.red : .orange).opacity(0.1))
                            .clipShape(Capsule())
                    }

                    Spacer()

                    // Actions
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
            }
            .padding()

            Divider()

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
            // Only allow the initial load, open links in browser
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                return .cancel
            }
            return .allow
        }
    }
}
