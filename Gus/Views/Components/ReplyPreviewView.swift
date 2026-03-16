import SwiftUI

struct ReplyPreviewView: View {
    let parentContent: String
    let parentPersonalityEmoji: String
    let parentPersonalityName: String

    var body: some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(Color.blue.opacity(0.4))
                .frame(width: 2)
            if !parentPersonalityEmoji.isEmpty {
                Text(parentPersonalityEmoji)
                    .font(.system(size: 10))
            }
            Text(parentPersonalityName.isEmpty ? "Message" : parentPersonalityName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(String(parentContent.prefix(80)))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(6)
    }
}
