import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct EmailComposeView: View {
    let modelContext: ModelContext
    let composeService: EmailComposeService
    let accounts: [EmailAccount]
    var replyToMessage: EmailMessage?
    var isReplyAll: Bool = false
    var isForward: Bool = false
    let onDismiss: () -> Void

    @State private var selectedAccountID: UUID?
    @State private var toField: String = ""
    @State private var ccField: String = ""
    @State private var bccField: String = ""
    @State private var subject: String = ""
    @State private var bodyText: String = ""
    @State private var bodyAttributedText = NSAttributedString()
    @State private var showCC: Bool = false
    @State private var isSending: Bool = false
    @State private var errorMessage: String?
    @State private var suggestions: [EmailSuggestionService.ReplySuggestion] = []
    @State private var composeAttachments: [ComposeAttachment] = []
    @State private var composeSessionID = UUID()
    @State private var sizeWarning: String?
    @State private var activeDraft: EmailDraft?
    @State private var autosaveTask: Task<Void, Never>?
    @State private var hasSent = false

    private let stagingService = ComposeStagingService()

    /// Size limit in bytes per provider.
    private var attachmentSizeLimit: Int {
        guard let accountID = selectedAccountID,
              let account = accounts.first(where: { $0.id == accountID }) else {
            return 18 * 1024 * 1024 // default to Gmail limit
        }
        switch account.provider {
        case .outlook: return 150 * 1024 * 1024
        case .gmail:   return 18 * 1024 * 1024
        }
    }

    private var totalAttachmentSize: Int {
        composeAttachments.reduce(0) { $0 + $1.fileSize }
    }

    private var isSizeLimitExceeded: Bool {
        totalAttachmentSize > attachmentSizeLimit
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(headerTitle)
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    persistDraftNow()
                    stagingService.cleanup(sessionID: composeSessionID)
                    onDismiss()
                }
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
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                handleHeaderDrop(providers)
            }

            Divider()

            // Attachment bar (always visible — contains the Attach button)
            ComposeAttachmentBar(
                attachments: $composeAttachments,
                onAttachFile: openFilePicker
            )

            // Size warning
            if let warning = sizeWarning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal)
                    .padding(.vertical, 2)
            }

            Divider()

            // Suggestion chips (for replies)
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.label) { suggestion in
                            Button {
                                bodyText = suggestion.body
                                bodyAttributedText = NSAttributedString(string: suggestion.body)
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
            ComposeBodyEditor(
                attributedText: $bodyAttributedText,
                onNonImageDrop: handleNonImageDrop
            )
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
                .disabled(isSending || toField.isEmpty || selectedAccountID == nil || isSizeLimitExceeded)
            }
            .padding()
        }
        .frame(width: 550, height: 560)
        .onAppear {
            selectedAccountID = replyToMessage.flatMap { message in
                accounts.first(where: { $0.id == message.accountID })?.id
            } ?? accounts.first?.id
            if let reply = replyToMessage {
                if isForward {
                    toField = ""
                    subject = reply.subject.hasPrefix("Fwd:") ? reply.subject : "Fwd: \(reply.subject)"
                    let fwdHeader = "\n\n---------- Forwarded message ----------\nFrom: \(reply.fromName) <\(reply.fromAddress)>\nSubject: \(reply.subject)\n\n"
                    bodyText = fwdHeader + reply.bodyText
                } else {
                    toField = reply.fromAddress
                    if isReplyAll {
                        // Add all To/CC recipients except yourself
                        let myAddr = accounts.first?.emailAddress.lowercased() ?? ""
                        let allRecipients = (reply.toAddresses + reply.ccAddresses)
                            .filter { $0.lowercased() != myAddr && $0.lowercased() != reply.fromAddress.lowercased() }
                        ccField = allRecipients.joined(separator: ", ")
                        if !ccField.isEmpty { showCC = true }
                    }
                    subject = reply.subject.hasPrefix("Re:") ? reply.subject : "Re: \(reply.subject)"
                }
            }
            restoreDraftIfAvailable()
        }
        .onChange(of: composeAttachments) {
            updateSizeWarning()
            scheduleAutosave()
        }
        .onChange(of: selectedAccountID) {
            updateSizeWarning()
            restoreDraftIfAvailable()
        }
        .onChange(of: toField) { scheduleAutosave() }
        .onChange(of: ccField) { scheduleAutosave() }
        .onChange(of: bccField) { scheduleAutosave() }
        .onChange(of: subject) { scheduleAutosave() }
        .onChange(of: bodyAttributedText) { scheduleAutosave() }
        .onDisappear {
            autosaveTask?.cancel()
            if !hasSent {
                persistDraftNow()
            }
        }
    }

    private var headerTitle: String {
        if isForward { return "Forward" }
        if isReplyAll { return "Reply All" }
        if replyToMessage != nil { return "Reply" }
        return "New Email"
    }

    // MARK: - Size Validation

    private func updateSizeWarning() {
        if isSizeLimitExceeded {
            let limitMB = attachmentSizeLimit / (1024 * 1024)
            let totalMB = String(format: "%.1f", Double(totalAttachmentSize) / (1024 * 1024))
            sizeWarning = "Attachments (\(totalMB) MB) exceed the \(limitMB) MB limit"
        } else {
            sizeWarning = nil
        }
    }

    // MARK: - File Picker

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            stageAndAddAttachment(url: url)
        }
    }

    // MARK: - Drop Handlers

    private func handleNonImageDrop(_ urls: [URL]) {
        for url in urls {
            stageAndAddAttachment(url: url)
        }
    }

    private func handleHeaderDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in
                        stageAndAddAttachment(url: url)
                    }
                }
            }
        }
        return handled
    }

    // MARK: - Staging

    private func stageAndAddAttachment(url: URL) {
        let filename = url.lastPathComponent
        do {
            let stagedURL = try stagingService.stageFile(
                sourceURL: url,
                filename: filename,
                sessionID: composeSessionID
            )
            let fileSize = (try? FileManager.default.attributesOfItem(atPath: stagedURL.path)[.size] as? Int) ?? 0
            let contentType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            let attachment = ComposeAttachment(
                id: UUID(),
                filename: filename,
                contentType: contentType,
                fileURL: stagedURL,
                fileSize: fileSize,
                isForwarded: false
            )
            composeAttachments.append(attachment)
        } catch {
            errorMessage = "Failed to attach \(filename): \(error.localizedDescription)"
        }
    }

    // MARK: - Send

    private func sendEmail() {
        guard let accountID = selectedAccountID,
              let account = accounts.first(where: { $0.id == accountID }) else { return }

        let toAddresses = toField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let ccAddresses = ccField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let bccAddresses = bccField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        // Extract body + inline images from the rich text editor
        let extraction = ComposeBodyExtractor.extract(
            from: bodyAttributedText,
            sessionID: composeSessionID,
            stagingService: stagingService
        )

        var data = EmailComposeData(
            toAddresses: toAddresses,
            ccAddresses: ccAddresses,
            bccAddresses: bccAddresses,
            subject: subject,
            bodyText: extraction.bodyText,
            bodyHTML: extraction.bodyHTML
        )
        data.attachments = composeAttachments
        data.inlineImages = extraction.inlineImages

        isSending = true
        Task {
            do {
                if isForward {
                    try await composeService.forward(account: account, data: data)
                } else if let reply = replyToMessage {
                    try await composeService.reply(account: account, messageID: reply.providerMessageID, data: data)
                } else {
                    try await composeService.send(account: account, data: data)
                }
                await MainActor.run {
                    hasSent = true
                    if let draft = activeDraft {
                        composeService.deleteDraft(draft)
                        activeDraft = nil
                    }
                }
                stagingService.cleanup(sessionID: composeSessionID)
                await MainActor.run { onDismiss() }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isSending = false
                }
            }
        }
    }

    // MARK: - Drafts

    @MainActor
    private func restoreDraftIfAvailable() {
        guard let accountID = selectedAccountID else { return }
        let drafts = composeService.drafts(for: accountID)
        let matching = drafts.first(where: draftMatchesComposeContext(_:))
        guard let matching else { return }
        activeDraft = matching
        toField = matching.toAddresses.joined(separator: ", ")
        ccField = matching.ccAddresses.joined(separator: ", ")
        bccField = matching.bccAddresses.joined(separator: ", ")
        subject = matching.subject
        bodyText = matching.bodyText
        bodyAttributedText = NSAttributedString(string: matching.bodyText)
    }

    @MainActor
    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            persistDraftNow()
        }
    }

    @MainActor
    private func persistDraftNow() {
        guard let accountID = selectedAccountID else { return }
        let extraction = ComposeBodyExtractor.extract(
            from: bodyAttributedText,
            sessionID: composeSessionID,
            stagingService: stagingService
        )
        let to = toField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let cc = ccField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let bcc = bccField.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        guard !to.isEmpty || !cc.isEmpty || !bcc.isEmpty || !subject.isEmpty || !extraction.bodyText.isEmpty else { return }

        let draft = activeDraft ?? EmailDraft(accountID: accountID)
        draft.accountID = accountID
        draft.toAddresses = to
        draft.ccAddresses = cc
        draft.bccAddresses = bcc
        draft.subject = subject
        draft.bodyText = extraction.bodyText
        draft.bodyHTML = extraction.bodyHTML
        draft.inReplyToMessageID = replyToMessage?.providerMessageID ?? ""
        draft.threadID = replyToMessage?.threadID ?? ""
        composeService.saveDraft(draft)
        activeDraft = draft
    }

    private func draftMatchesComposeContext(_ draft: EmailDraft) -> Bool {
        if let replyToMessage {
            return draft.inReplyToMessageID == replyToMessage.providerMessageID
        }
        return draft.inReplyToMessageID.isEmpty
    }
}
