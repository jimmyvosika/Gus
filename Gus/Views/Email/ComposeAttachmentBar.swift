// Gus/Views/Email/ComposeAttachmentBar.swift
import SwiftUI
import UniformTypeIdentifiers

/// Horizontal scrolling bar showing attachment chips for outgoing emails.
/// Sits between the header form and the body editor in EmailComposeView.
struct ComposeAttachmentBar: View {
    @Binding var attachments: [ComposeAttachment]
    var onAttachFile: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(attachments) { attachment in
                        attachmentChip(attachment)
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if !attachments.isEmpty {
                    Text(summaryText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Button(action: onAttachFile) {
                    Label("Attach", systemImage: "paperclip")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial)
    }

    private func attachmentChip(_ attachment: ComposeAttachment) -> some View {
        HStack(spacing: 4) {
            Image(systemName: attachment.fileType.sfSymbol)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Text(attachment.filename)
                .font(.system(size: 11))
                .lineLimit(1)

            Text(attachment.formattedFileSize)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)

            if attachment.isForwarded {
                Text("Fwd")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }

            Button {
                removeAttachment(attachment)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var summaryText: String {
        let count = attachments.count
        let totalSize = attachments.reduce(0) { $0 + $1.fileSize }
        let sizeStr: String
        if totalSize < 1024 {
            sizeStr = "\(totalSize) B"
        } else if totalSize < 1024 * 1024 {
            sizeStr = "\(totalSize / 1024) KB"
        } else {
            sizeStr = String(format: "%.1f MB", Double(totalSize) / (1024 * 1024))
        }
        return "\(count) file\(count == 1 ? "" : "s") · \(sizeStr)"
    }

    private func removeAttachment(_ attachment: ComposeAttachment) {
        attachments.removeAll { $0.id == attachment.id }
    }
}
