import SwiftUI

struct PersonalityBadgeView: View {
    let emoji: String
    let name: String
    let category: String
    let modelName: String
    let providerRaw: String
    let timestamp: Date

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(categoryGradient)
                    .frame(width: 28, height: 28)
                Text(emoji.isEmpty ? "🤖" : emoji)
                    .font(.system(size: 13))
            }
            Text(name.isEmpty ? "AI Agent" : name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
            if !modelName.isEmpty {
                HStack(spacing: 3) {
                    Text(modelName)
                    Text(isLocal ? "local" : "cloud")
                }
                .font(.system(size: 9, weight: .medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(isLocal ? Color.purple.opacity(0.15) : Color.green.opacity(0.15))
                .foregroundStyle(isLocal ? .purple : .green)
                .clipShape(Capsule())
            }
            Spacer()
            Text(timestamp, style: .time)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private var isLocal: Bool {
        providerRaw == "ollama" || providerRaw == "bitnet"
    }

    private var categoryGradient: LinearGradient {
        let colors: [Color] = switch PersonalityCategory(rawValue: category) {
        case .ideation: [.orange, .yellow]
        case .engineering: [.blue, .cyan]
        case .research: [.purple, .indigo]
        case .strategy: [.green, .mint]
        case .qualityControl: [.red, .pink]
        case nil: [.gray, .gray.opacity(0.7)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
