import SwiftUI

struct WhatsAppSettingsView: View {
    @State private var accessToken: String = ""
    @State private var phoneNumberID: String = ""
    @State private var verifyToken: String = ""
    @State private var recipientNumber: String = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var saveIndicator: String? = nil
    @State private var testStatus: String? = nil
    @State private var isLoaded: Bool = false
    let whatsAppService: WhatsAppService?

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                // Credentials
                VStack(spacing: 8) {
                    credentialField("Access Token", text: $accessToken, isSecure: true)
                    credentialField("Phone Number ID", text: $phoneNumberID, isSecure: false)
                    credentialField("Verify Token", text: $verifyToken, isSecure: true)
                    credentialField("Recipient Number", text: $recipientNumber, isSecure: false)
                }
                .onChange(of: accessToken) { debounceSave() }
                .onChange(of: phoneNumberID) { debounceSave() }
                .onChange(of: verifyToken) { debounceSave() }
                .onChange(of: recipientNumber) { debounceSave() }

                // Actions
                HStack(spacing: 12) {
                    Button("Send Test Message") {
                        sendTest()
                    }
                    .disabled(whatsAppService == nil || !KeychainHelper.isConfigured)

                    if let status = testStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(status.contains("Sent") ? .green : .red)
                    }

                    Spacer()
                }

                // Status
                HStack(spacing: 8) {
                    Circle()
                        .fill(KeychainHelper.isConfigured ? Color.green : Color.red)
                        .frame(width: 6, height: 6)

                    if let indicator = saveIndicator {
                        Text(indicator)
                            .font(.caption)
                            .foregroundStyle(indicator.contains("✓") ? .green : .red)
                    } else {
                        Text(KeychainHelper.isConfigured ? "Configured" : "Not configured")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let lastSent = whatsAppService?.lastSentAt {
                        Text("Last sent: \(lastSent.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }

                    if let error = whatsAppService?.lastError {
                        Text("Error: \(error)")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "message.fill")
                    .foregroundStyle(.green)
                Text("WhatsApp Integration")
                    .font(.subheadline.weight(.semibold))
            }
        }
        .onAppear { loadCredentials() }
    }

    private func credentialField(_ label: String, text: Binding<String>, isSecure: Bool) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .trailing)
            if isSecure {
                SecureField("", text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
            } else {
                TextField("", text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
            }
        }
    }

    private func loadCredentials() {
        accessToken = KeychainHelper.load(key: .accessToken) ?? ""
        phoneNumberID = KeychainHelper.load(key: .phoneNumberID) ?? ""
        verifyToken = KeychainHelper.load(key: .verifyToken) ?? ""
        recipientNumber = KeychainHelper.load(key: .recipientNumber) ?? ""
        // Delay setting isLoaded so initial load doesn't trigger save
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            isLoaded = true
        }
    }

    private func debounceSave() {
        // Don't save during initial load from Keychain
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
        if !accessToken.isEmpty {
            allSaved = KeychainHelper.save(key: .accessToken, value: accessToken) && allSaved
        }
        if !phoneNumberID.isEmpty {
            allSaved = KeychainHelper.save(key: .phoneNumberID, value: phoneNumberID) && allSaved
        }
        if !verifyToken.isEmpty {
            allSaved = KeychainHelper.save(key: .verifyToken, value: verifyToken) && allSaved
        }
        if !recipientNumber.isEmpty {
            allSaved = KeychainHelper.save(key: .recipientNumber, value: recipientNumber) && allSaved
        }
        whatsAppService?.refreshConfiguration()
        saveIndicator = allSaved ? "✓ Saved" : "✗ Save failed"

        // Clear indicator after 2 seconds
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            saveIndicator = nil
        }
    }

    private func sendTest() {
        guard let service = whatsAppService else { return }
        testStatus = "Sending..."
        Task {
            // Use hello_world template — works without 24-hour messaging window
            await service.sendTemplate(name: "hello_world", languageCode: "en_US")
            await MainActor.run {
                testStatus = service.lastError == nil ? "Sent!" : "Failed: \(service.lastError ?? "")"
            }
        }
    }
}
