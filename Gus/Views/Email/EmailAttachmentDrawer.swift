// Gus/Views/Email/EmailAttachmentDrawer.swift
import SwiftUI
import SwiftData

struct EmailAttachmentDrawer: View {
    let messageID: UUID
    @State private var isExpanded = true
    @State private var attachmentPendingUnsafeDownload: EmailAttachment?
    @State private var isDownloadingIDs: Set<UUID> = []

    @Query private var attachments: [EmailAttachment]
    @Environment(\.modelContext) private var modelContext

    init(messageID: UUID) {
        self.messageID = messageID
        _attachments = Query(
            filter: #Predicate<EmailAttachment> { $0.localMessageID == messageID && $0.isInline == false },
            sort: [SortDescriptor(\EmailAttachment.filename)]
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Summary bar
            summaryBar

            if isExpanded && !attachments.isEmpty {
                Divider()
                chipRow
                thumbnailStrip
            }
        }
        .background(.regularMaterial)
        .alert("Download quarantined attachment?", isPresented: Binding(
            get: { attachmentPendingUnsafeDownload != nil },
            set: { if !$0 { attachmentPendingUnsafeDownload = nil } }
        )) {
            Button("Cancel", role: .cancel) {
                attachmentPendingUnsafeDownload = nil
            }
            Button("Download Anyway", role: .destructive) {
                if let attachment = attachmentPendingUnsafeDownload {
                    Task { await downloadAttachment(attachment, overrideQuarantine: true) }
                }
                attachmentPendingUnsafeDownload = nil
            }
        } message: {
            Text("This attachment was quarantined by threat policy. Downloading may be unsafe.")
        }
    }

    // MARK: - Summary Bar

    private var summaryBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "paperclip")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Text("\(attachments.count) attachment\(attachments.count == 1 ? "" : "s")")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            let totalSize = attachments.reduce(0) { $0 + $1.fileSize }
            if totalSize > 0 {
                Text("(\(formattedSize(totalSize)))")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 2) {
                    Text(isExpanded ? "Hide" : "Show")
                        .font(.system(size: 11))
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Chip Row

    private var chipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    attachmentChip(attachment)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private func attachmentChip(_ attachment: EmailAttachment) -> some View {
        HStack(spacing: 4) {
            Image(systemName: chipIcon(for: attachment))
                .font(.system(size: 11))
                .foregroundStyle(chipColor(for: attachment))

            Text(attachment.filename)
                .font(.system(size: 11))
                .lineLimit(1)

            Text(attachment.formattedFileSize)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)

            if attachment.downloadStatus == .notDownloaded || attachment.downloadStatus == .failed {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.blue)
            } else if attachment.downloadStatus == .downloading {
                ProgressView()
                    .controlSize(.mini)
            } else if isDownloadingIDs.contains(attachment.id) {
                ProgressView()
                    .controlSize(.mini)
            } else if attachment.downloadStatus == .quarantined {
                Image(systemName: "lock.shield")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(chipBackground(for: attachment))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onTapGesture {
            handleChipTap(attachment)
        }
    }

    // MARK: - Thumbnail Strip

    private var thumbnailStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    thumbnailCard(attachment)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func thumbnailCard(_ attachment: EmailAttachment) -> some View {
        VStack(spacing: 4) {
            Group {
                if let thumbData = attachment.thumbnailData,
                   let nsImage = NSImage(data: thumbData) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    // SF Symbol placeholder
                    VStack(spacing: 4) {
                        Image(systemName: attachment.fileType.sfSymbol)
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                        Text(fileExtension(attachment.filename))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .textCase(.uppercase)
                    }
                }
            }
            .frame(width: 120, height: 90)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                if attachment.downloadStatus == .quarantined {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.orange.opacity(0.15))
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.orange)
                }
            }

            Text(attachment.filename)
                .font(.system(size: 9))
                .lineLimit(1)
                .frame(maxWidth: 120)
        }
        .onTapGesture {
            handleChipTap(attachment)
        }
    }

    // MARK: - Actions

    private func handleChipTap(_ attachment: EmailAttachment) {
        switch attachment.downloadStatus {
        case .downloaded:
            if let url = attachment.localURL {
                AttachmentQuickLookCoordinator.shared.preview(fileURL: url)
            }
        case .quarantined:
            attachmentPendingUnsafeDownload = attachment
        case .failed, .notDownloaded:
            Task { await downloadAttachment(attachment, overrideQuarantine: false) }
        case .downloading:
            break // No-op
        }
    }

    @MainActor
    private func downloadAttachment(_ attachment: EmailAttachment, overrideQuarantine: Bool) async {
        if attachment.downloadStatus == .quarantined, !overrideQuarantine {
            attachmentPendingUnsafeDownload = attachment
            return
        }
        if isDownloadingIDs.contains(attachment.id) { return }
        isDownloadingIDs.insert(attachment.id)
        defer { isDownloadingIDs.remove(attachment.id) }

        guard let message = try? modelContext.fetch(
            FetchDescriptor<EmailMessage>(
                predicate: #Predicate { $0.id == messageID }
            )
        ).first else { return }
        let accountID = message.accountID

        guard let account = try? modelContext.fetch(
            FetchDescriptor<EmailAccount>(
                predicate: #Predicate { $0.id == accountID }
            )
        ).first,
        let token = account.accessTokenData.flatMap({ String(data: $0, encoding: .utf8) }) else { return }

        let provider: any EmailProviderProtocol = account.provider == .gmail ? GmailProvider() : OutlookProvider()
        let attachmentService = EmailAttachmentService(modelContext: modelContext)
        await attachmentService.downloadAttachment(
            attachment,
            provider: provider,
            accessToken: token,
            accountID: account.id,
            providerMessageID: message.providerMessageID
        )
    }

    // MARK: - Helpers

    private func chipIcon(for attachment: EmailAttachment) -> String {
        if attachment.downloadStatus == .quarantined { return "lock.shield" }
        return attachment.fileType.sfSymbol
    }

    private func chipColor(for attachment: EmailAttachment) -> Color {
        switch attachment.downloadStatus {
        case .quarantined: return .orange
        case .failed: return .red
        default: return .secondary
        }
    }

    private func chipBackground(for attachment: EmailAttachment) -> Color {
        switch attachment.downloadStatus {
        case .quarantined: return .orange.opacity(0.08)
        case .failed: return .red.opacity(0.08)
        default: return .secondary.opacity(0.08)
        }
    }

    private func fileExtension(_ filename: String) -> String {
        (filename as NSString).pathExtension
    }

    private func formattedSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(bytes / 1024) KB" }
        return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
    }
}
