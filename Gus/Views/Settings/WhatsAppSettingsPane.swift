import SwiftUI
import AppKit

struct WhatsAppSettingsPane: View {
    @State private var accessToken: String = ""
    @State private var phoneNumberID: String = ""
    @State private var verifyToken: String = ""
    @State private var recipientNumber: String = ""
    @State private var allowedSenders: String = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var saveIndicator: String? = nil
    @State private var testStatus: String? = nil
    @State private var isLoaded: Bool = false
    let whatsAppService: WhatsAppService?

    var body: some View {
        Form {
            Section("Credentials") {
                SecureField("Access Token", text: $accessToken)
                    .textFieldStyle(.roundedBorder)
                TextField("Phone Number ID", text: $phoneNumberID)
                    .textFieldStyle(.roundedBorder)
                SecureField("Verify Token", text: $verifyToken)
                    .textFieldStyle(.roundedBorder)
                TextField("Recipient Number", text: $recipientNumber)
                    .textFieldStyle(.roundedBorder)
            }
            .onChange(of: accessToken) { _, _ in debounceSave() }
            .onChange(of: phoneNumberID) { _, _ in debounceSave() }
            .onChange(of: verifyToken) { _, _ in debounceSave() }
            .onChange(of: recipientNumber) { _, _ in debounceSave() }

            Section("Security") {
                TextField("Allowed Sender Numbers", text: $allowedSenders)
                    .textFieldStyle(.roundedBorder)
                Text("Comma-separated phone numbers with country code (e.g. 15551234567). Leave empty to accept from any number.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onChange(of: allowedSenders) { _, _ in debounceSave() }

            Section("Status") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(KeychainHelper.isConfigured ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text(KeychainHelper.isConfigured ? "Configured" : "Not configured")
                        .font(.callout)

                    Spacer()

                    if let indicator = saveIndicator {
                        Text(indicator)
                            .font(.caption)
                            .foregroundStyle(indicator.contains("✓") ? .green : .red)
                    }
                }

                if let lastSent = whatsAppService?.lastSentAt {
                    Text("Last sent: \(lastSent.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = whatsAppService?.lastError {
                    Text("Error: \(error)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Webhook Configuration") {
                let webhookURL = "http://\(webhookHostname):19820/v1/whatsapp/webhook"
                HStack {
                    Text(webhookURL)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(webhookURL, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .help("Copy to clipboard")
                }
                Text("Use a tunnel (e.g. ngrok, Cloudflare Tunnel) to expose this URL for external access from Meta's servers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button("Send Test Message") {
                        sendTest()
                    }
                    .disabled(whatsAppService == nil || !KeychainHelper.isConfigured)

                    if let status = testStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(status.contains("Sent") ? .green : .red)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("WhatsApp")
        .onAppear { loadCredentials() }
    }

    /// Resolve the local hostname for the webhook URL display.
    private var webhookHostname: String {
        ProcessInfo.processInfo.hostName
    }

    private func loadCredentials() {
        accessToken = KeychainHelper.load(key: .accessToken) ?? ""
        phoneNumberID = KeychainHelper.load(key: .phoneNumberID) ?? ""
        verifyToken = KeychainHelper.load(key: .verifyToken) ?? ""
        recipientNumber = KeychainHelper.load(key: .recipientNumber) ?? ""
        allowedSenders = KeychainHelper.load(key: .allowedSenders) ?? ""
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            isLoaded = true
        }
    }

    private func debounceSave() {
        guard isLoaded else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            saveCredentials()
        }
    }

    private func saveCredentials() {
        var allSaved = true
        allSaved = saveOrDelete(.accessToken, value: accessToken) && allSaved
        allSaved = saveOrDelete(.phoneNumberID, value: phoneNumberID) && allSaved
        allSaved = saveOrDelete(.verifyToken, value: verifyToken) && allSaved
        allSaved = saveOrDelete(.recipientNumber, value: recipientNumber) && allSaved
        allSaved = saveOrDelete(.allowedSenders, value: allowedSenders) && allSaved
        whatsAppService?.refreshConfiguration()
        saveIndicator = allSaved ? "✓ Saved" : "✗ Save failed"
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            saveIndicator = nil
        }
    }

    private func saveOrDelete(_ key: KeychainHelper.Key, value: String) -> Bool {
        if value.isEmpty {
            KeychainHelper.delete(key: key)
            return true
        } else {
            return KeychainHelper.save(key: key, value: value)
        }
    }

    private func sendTest() {
        guard let service = whatsAppService else { return }
        testStatus = "Sending..."
        Task {
            await service.sendTemplate(name: "hello_world", languageCode: "en_US")
            await MainActor.run {
                testStatus = service.lastError == nil ? "Sent!" : "Failed: \(service.lastError ?? "")"
            }
        }
    }
}
