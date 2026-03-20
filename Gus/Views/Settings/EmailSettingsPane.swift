import SwiftUI
import SwiftData

struct EmailSettingsPane: View {
    @State private var gmailClientID: String = ""
    @State private var gmailClientSecret: String = ""
    @State private var outlookClientID: String = ""
    @State private var outlookClientSecret: String = ""
    @State private var escalationRecipient: String = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var saveIndicator: String? = nil
    @State private var isLoaded: Bool = false
    @State private var connectingProvider: EmailProvider? = nil
    @State private var connectError: String? = nil

    @Environment(\.modelContext) private var modelContext
    @Query private var accounts: [EmailAccount]

    let oauthService: OAuthService?

    var body: some View {
        Form {
            Section("Connected Accounts") {
                if accounts.isEmpty {
                    Text("No email accounts connected")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(accounts, id: \.id) { account in
                        HStack {
                            Image(systemName: account.provider.icon)
                            VStack(alignment: .leading) {
                                Text(account.emailAddress)
                                    .font(.callout)
                                Text(account.provider.label)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Circle()
                                .fill(account.syncStatus == .error ? Color.red : Color.green)
                                .frame(width: 8, height: 8)
                            Button(role: .destructive) {
                                deleteAccount(account)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                HStack {
                    Button("Connect Gmail") {
                        connectAccount(provider: .gmail)
                    }
                    .disabled(connectingProvider != nil || gmailClientID.isEmpty)

                    Button("Connect Outlook") {
                        connectAccount(provider: .outlook)
                    }
                    .disabled(connectingProvider != nil || outlookClientID.isEmpty)

                    if connectingProvider != nil {
                        ProgressView()
                            .scaleEffect(0.7)
                    }
                }

                if let error = connectError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Gmail Credentials") {
                TextField("Client ID", text: $gmailClientID)
                    .textFieldStyle(.roundedBorder)
                SecureField("Client Secret", text: $gmailClientSecret)
                    .textFieldStyle(.roundedBorder)
            }
            .onChange(of: gmailClientID) { _, _ in debounceSave() }
            .onChange(of: gmailClientSecret) { _, _ in debounceSave() }

            Section("Outlook Credentials") {
                TextField("Client ID", text: $outlookClientID)
                    .textFieldStyle(.roundedBorder)
                SecureField("Client Secret", text: $outlookClientSecret)
                    .textFieldStyle(.roundedBorder)
            }
            .onChange(of: outlookClientID) { _, _ in debounceSave() }
            .onChange(of: outlookClientSecret) { _, _ in debounceSave() }

            Section("Agent Escalation") {
                TextField("Escalation Recipient Email", text: $escalationRecipient)
                    .textFieldStyle(.roundedBorder)
                Text("Agent questions will be emailed to this address when the email escalation channel is used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onChange(of: escalationRecipient) { _, _ in debounceSave() }

            Section("Behavior") {
                Toggle("Ask before acting", isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: "email.confirmBeforeExecuting") },
                    set: { UserDefaults.standard.set($0, forKey: "email.confirmBeforeExecuting") }
                ))
                Text("When on, GUS shows you a preview of what it will do and waits for your confirmation. When off, actions execute immediately with an 8-second undo window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                Toggle("Use Cognitive Layer", isOn: Binding(
                    get: { CognitiveSettings.shared.useCognitiveLayerForEmail },
                    set: { CognitiveSettings.shared.useCognitiveLayerForEmail = $0 }
                ))
                Text("When on, email commands use the unified cognitive layer (model orchestration, safety gateway, decision records). When off, uses the legacy direct routing path.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Data") {
                ForEach(accounts, id: \.id) { account in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.emailAddress)
                                .font(.callout)
                            Text("Clears all synced messages and re-fetches with correct timestamps")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Re-sync") {
                            resyncAllMessages(for: account)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                if accounts.isEmpty {
                    Text("No accounts connected")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Status") {
                HStack {
                    Circle()
                        .fill(accounts.contains(where: { $0.isActive }) ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text(accounts.contains(where: { $0.isActive }) ? "\(accounts.count) account(s) connected" : "No accounts")
                        .font(.callout)
                    Spacer()
                    if let indicator = saveIndicator {
                        Text(indicator)
                            .font(.caption)
                            .foregroundStyle(indicator.contains("✓") ? .green : .red)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Email")
        .onAppear { loadCredentials() }
    }

    private func loadCredentials() {
        gmailClientID = KeychainHelper.load(key: .gmailClientID) ?? ""
        gmailClientSecret = KeychainHelper.load(key: .gmailClientSecret) ?? ""
        outlookClientID = KeychainHelper.load(key: .outlookClientID) ?? ""
        outlookClientSecret = KeychainHelper.load(key: .outlookClientSecret) ?? ""
        escalationRecipient = KeychainHelper.load(key: .emailEscalationRecipient) ?? ""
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
        allSaved = saveOrDelete(.gmailClientID, value: gmailClientID) && allSaved
        allSaved = saveOrDelete(.gmailClientSecret, value: gmailClientSecret) && allSaved
        allSaved = saveOrDelete(.outlookClientID, value: outlookClientID) && allSaved
        allSaved = saveOrDelete(.outlookClientSecret, value: outlookClientSecret) && allSaved
        allSaved = saveOrDelete(.emailEscalationRecipient, value: escalationRecipient) && allSaved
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

    /// Deletes all synced messages for an account and clears delta tokens so the next sync
    /// does a full re-fetch — use this to correct stale timestamps.
    private func resyncAllMessages(for account: EmailAccount) {
        let accountID = account.id
        let msgDesc = FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.accountID == accountID })
        if let messages = try? modelContext.fetch(msgDesc) {
            messages.forEach { modelContext.delete($0) }
        }
        let folderDesc = FetchDescriptor<EmailFolder>(predicate: #Predicate { $0.accountID == accountID })
        if let folders = try? modelContext.fetch(folderDesc) {
            folders.forEach { $0.deltaLink = "" }
        }
        try? modelContext.save()
    }

    /// Deletes an account and all SwiftData records scoped to it (messages, folders, drafts).
    private func deleteAccount(_ account: EmailAccount) {
        let accountID = account.id
        let messagePredicate = #Predicate<EmailMessage> { $0.accountID == accountID }
        let folderPredicate  = #Predicate<EmailFolder>  { $0.accountID == accountID }
        let draftPredicate   = #Predicate<EmailDraft>   { $0.accountID == accountID }

        if let messages = try? modelContext.fetch(FetchDescriptor<EmailMessage>(predicate: messagePredicate)) {
            messages.forEach { modelContext.delete($0) }
        }
        if let folders = try? modelContext.fetch(FetchDescriptor<EmailFolder>(predicate: folderPredicate)) {
            folders.forEach { modelContext.delete($0) }
        }
        if let drafts = try? modelContext.fetch(FetchDescriptor<EmailDraft>(predicate: draftPredicate)) {
            drafts.forEach { modelContext.delete($0) }
        }
        modelContext.delete(account)
        try? modelContext.save()
    }

    private func connectAccount(provider: EmailProvider) {
        guard let oauth = oauthService else { return }
        connectingProvider = provider
        connectError = nil
        Task { @MainActor in
            do {
                let token = try await oauth.authenticate(provider: provider)
                let account = EmailAccount(emailAddress: "Fetching...", provider: provider)
                account.accessTokenData = token.accessToken.data(using: .utf8)
                if let refresh = token.refreshToken {
                    account.refreshTokenData = refresh.data(using: .utf8)
                }
                account.tokenExpiresAt = Date().addingTimeInterval(Double(token.expiresIn))
                modelContext.insert(account)
                try? modelContext.save()
                connectingProvider = nil
            } catch {
                connectError = error.localizedDescription
                connectingProvider = nil
            }
        }
    }
}
