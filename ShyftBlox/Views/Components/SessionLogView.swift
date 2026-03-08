import SwiftUI
import Combine

/// Real-time streaming log viewer for a workbench session.
/// Polls the log file every 500ms and auto-scrolls to bottom.
struct SessionLogView: View {
    let session: WorkbenchSession
    let workbenchManager: WorkbenchManager
    let onSendInput: (String) -> Void
    let onStop: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var logContent: String = ""
    @State private var readPosition: Int = 0
    @State private var autoScroll: Bool = true
    @State private var inputText: String = ""
    @State private var timer: AnyCancellable?

    var body: some View {
        VStack(spacing: 0) {
            // Header
            headerBar

            Divider()

            // Log content
            ScrollViewReader { proxy in
                ScrollView {
                    Text(logContent.isEmpty ? "Waiting for output..." : logContent)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(logContent.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .textSelection(.enabled)

                    Color.clear
                        .frame(height: 1)
                        .id("logBottom")
                }
                .onChange(of: logContent) { _, _ in
                    if autoScroll {
                        withAnimation(.easeOut(duration: 0.1)) {
                            proxy.scrollTo("logBottom", anchor: .bottom)
                        }
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))

            Divider()

            // Input bar (only for active sessions)
            if session.isActive {
                inputBar
            }

            // Footer
            footerBar
        }
        .onAppear { startPolling() }
        .onDisappear { stopPolling() }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            // Status dot
            Circle()
                .fill(Color(hex: session.status.colorHex))
                .frame(width: 8, height: 8)

            Text(session.label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            Text(session.commandSummary)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if session.isActive {
                if let duration = session.duration {
                    Text(formatDuration(duration))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                Button("Stop") {
                    onStop()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Text(session.status.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if session.exitCode >= 0 {
                    Text("exit \(session.exitCode)")
                        .font(.caption.monospaced())
                        .foregroundStyle(session.exitCode == 0 ? Color.secondary : Color.red)
                }
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Input Bar

    private var inputBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)

            TextField("Send input...", text: $inputText)
                .textFieldStyle(.plain)
                .font(.caption.monospaced())
                .onSubmit {
                    sendInput()
                }

            Button("Send") {
                sendInput()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(inputText.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 12) {
            Text("\(formatBytes(session.outputBytes)) captured")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Text(session.usedTmux ? "tmux" : "process")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary.opacity(0.5))
                .clipShape(Capsule())

            Spacer()

            Toggle("Auto-scroll", isOn: $autoScroll)
                .toggleStyle(.checkbox)
                .font(.caption)

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(logContent, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy log to clipboard")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: - Polling

    private func startPolling() {
        // Initial read
        let (text, pos) = workbenchManager.readLog(id: session.id, fromByte: 0)
        logContent = text
        readPosition = pos

        // Poll every 500ms
        timer = Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { _ in
                let (newText, newPos) = workbenchManager.readLog(id: session.id, fromByte: readPosition)
                if !newText.isEmpty {
                    logContent += newText
                    readPosition = newPos
                }
            }
    }

    private func stopPolling() {
        timer?.cancel()
        timer = nil
    }

    // MARK: - Helpers

    private func sendInput() {
        guard !inputText.isEmpty else { return }
        onSendInput(inputText)
        inputText = ""
    }

    private func formatDuration(_ interval: TimeInterval) -> String {
        let seconds = Int(interval)
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%d:%02d", m, s)
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(bytes / 1024) KB" }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
    }
}
