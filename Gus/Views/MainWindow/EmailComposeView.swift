import SwiftUI
import SwiftData

struct EmailComposeView: View {
    let modelContext: ModelContext
    let composeService: EmailComposeService
    let accounts: [EmailAccount]
    var replyToMessage: EmailMessage?
    let onDismiss: () -> Void

    @State private var selectedAccountID: UUID?
    @State private var toField: String = ""
    @State private var ccField: String = ""
    @State private var bccField: String = ""
    @State private var subject: String = ""
    @State private var bodyText: String = ""
    @State private var showCC: Bool = false
    @State private var isSending: Bool = false
    @State private var errorMessage: String?
    @State private var suggestions: [EmailSuggestionService.ReplySuggestion] = []

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(replyToMessage != nil ? "Reply" : "New Email")
                    .font(.headline)
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            Divider()

            Form {
                // Account selector
                if accounts.count > 1 {
                    Picker("From", selection: $selectedAccountID) {
                        ForEach(accounts) { account in
                            Text(account.emailAddress).tag(Optional(account.id))
                        }
                    }
                }

                TextField("To", text: $toField)
                    .textFieldStyle(.plain)

                if showCC {
                    TextField("CC", text: $ccField)
                        .textFieldStyle(.plain)
                    TextField("BCC", text: $bccField)
                        .textFieldStyle(.plain)
                } else {
                    Button("Show CC/BCC") { showCC = true }
                        .font(.caption)
                }

                TextField("Subject", text: $subject)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal)

            Divider()

            // Suggestion chips (for replies)
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.label) { suggestion in
                            Button {
                                bodyText = suggestion.body
                            } label: {
                                Text(suggestion.label)
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(.blue.opacity(0.1))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
            }

            // Body editor
            TextEditor(text: $bodyText)
                .font(.body)
                .padding(8)
                .frame(minHeight: 200)

            if let error = errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
            }

            Divider()

            // Send bar
            HStack {
                Spacer()
                Button(action: sendEmail) {
                    HStack {
                        if isSending {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text("Send")
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(isSending || toField.isEmpty || selectedAccountID == nil)
            }
            .padding()
        }
        .frame(width: 550, height: 500)
        .onAppear {
            selectedAccountID = accounts.first?.id
            if let reply = replyToMessage {
                toField = reply.fromAddress
                subject = reply.subject.hasPrefix("Re:") ? reply.subject : "Re: \(reply.subject)"
            }
        }
    }

    private func sendEmail() {
        guard let accountID = selectedAccountID,
              let account = accounts.first(where: { $0.id == accountID }) else { return }

        let toAddresses = toField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let ccAddresses = ccField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let bccAddresses = bccField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        let data = EmailComposeData(
            toAddresses: toAddresses,
            ccAddresses: ccAddresses,
            bccAddresses: bccAddresses,
            subject: subject,
            bodyText: bodyText,
            bodyHTML: ""
        )

        isSending = true
        Task {
            do {
                if let reply = replyToMessage {
                    try await composeService.reply(account: account, messageID: reply.providerMessageID, data: data)
                } else {
                    try await composeService.send(account: account, data: data)
                }
                await MainActor.run { onDismiss() }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isSending = false
                }
            }
        }
    }
}
